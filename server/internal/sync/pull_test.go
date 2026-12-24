package syncapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"campuscore/server/internal/httpx"
)

func bytesReader(b []byte) *bytes.Reader { return bytes.NewReader(b) }

func sendPull(t *testing.T, handler http.Handler, body any) (*httptest.ResponseRecorder, PullResponse) {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/pull", bytesReader(raw))
	req.Header.Set("Content-Type", "application/json")
	handler.ServeHTTP(rec, req)
	var page PullResponse
	if rec.Code == http.StatusOK {
		if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
			t.Fatalf("decode: %v (%s)", err, rec.Body.String())
		}
	}
	return rec, page
}

func seedPushes(t *testing.T, handler http.Handler, ops ...PushOperation) {
	t.Helper()
	rec, got := send(t, handler, oneOpBatch(t, ops...))
	if rec.Code != http.StatusOK {
		t.Fatalf("seed push: %d %s", rec.Code, rec.Body.String())
	}
	for _, result := range got.Results {
		if result.Disposition != DispositionAccepted {
			t.Fatalf("seed operation was not accepted: %+v", result)
		}
	}
}

func TestPullPagesInCommitOrderWithACursor(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	seedPushes(t, handler,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "attendance_event", "a-1", "append", 0, map[string]any{"status": "present"}),
		operation(t, "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", 2, "attendance_event", "a-2", "append", 0, map[string]any{"status": "absent"}),
		operation(t, "cccccccc-cccc-7ccc-8ccc-cccccccccccc", 3, "attendance_event", "a-3", "append", 0, map[string]any{"status": "late"}),
	)

	req := PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, Limit: 2}
	rec, first := sendPull(t, handler, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("first page: %d %s", rec.Code, rec.Body.String())
	}
	if len(first.Changes) != 2 || !first.HasMore || first.NextCursor != 2 {
		t.Fatalf("first page: %+v", first)
	}
	if first.Changes[0].EntityID != "a-1" || first.Changes[1].EntityID != "a-2" {
		t.Fatalf("order: %+v", first.Changes)
	}
	if first.Changes[0].Payload["status"] != "present" {
		t.Fatalf("payload missing: %+v", first.Changes[0])
	}

	req.Cursor = first.NextCursor
	_, second := sendPull(t, handler, req)
	if len(second.Changes) != 1 || second.HasMore || second.NextCursor != 3 {
		t.Fatalf("second page: %+v", second)
	}
	if second.Changes[0].OperationID == first.Changes[0].OperationID ||
		second.Changes[0].OperationID == first.Changes[1].OperationID {
		t.Fatalf("a page repeated a change")
	}

	// Asking for the same cursor again returns the same page: the server does not
	// advance a cursor the client never committed.
	_, again := sendPull(t, handler, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, Cursor: 2, Limit: 2})
	if len(again.Changes) != 1 || again.NextCursor != 3 {
		t.Fatalf("repeat: %+v", again)
	}
}

func TestPullNeverLeavesBranchScope(t *testing.T) {
	store := NewMemoryStore()
	admin := newTestServer(t, store, testSigner(t))
	// Two branches are pushed by an admin token.
	opOther := operation(t, "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", 2, "attendance_event", "b-1", "append", 0, map[string]any{"status": "present"})
	opOther.BranchID = otherUUID
	seedPushes(t, admin,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "attendance_event", "a-1", "append", 0, map[string]any{"status": "present"}),
		opOther,
	)

	srv, err := NewServer(store, testSigner(t), testLogger())
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	principal := testPrincipal()
	principal.Admin = false
	principal.Branches = []string{branchUUID}
	scoped := httpx.Chain(mux, testLogger(), fixedAuth{principal}, 1<<20)

	_, page := sendPull(t, scoped, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, Limit: 10})
	if len(page.Changes) != 1 || page.Changes[0].BranchID != branchUUID {
		t.Fatalf("scoped page: %+v", page)
	}

	// Asking for the other branch explicitly does not widen the token.
	rec, _ := sendPull(t, scoped, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, BranchIDs: []string{otherUUID}})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403", rec.Code)
	}

	// An allowed branch can be narrowed explicitly.
	_, narrowed := sendPull(t, scoped, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, BranchIDs: []string{branchUUID}})
	if len(narrowed.Changes) != 1 {
		t.Fatalf("narrowed: %+v", narrowed)
	}
}

func TestPullRejectedCallsAreNotInTheStream(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	_, rejected := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "mystery", "x", "create", 0, map[string]any{}),
	))
	if rejected.Results[0].Disposition != DispositionRejected {
		t.Fatalf("seed: %+v", rejected.Results[0])
	}
	_, page := sendPull(t, handler, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID})
	if len(page.Changes) != 0 || page.NextCursor != 0 || page.HasMore {
		t.Fatalf("rejected operation leaked into the stream: %+v", page)
	}
}

func TestPullStaleCursorIsConflict(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	seedPushes(t, handler,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "attendance_event", "a-1", "append", 0, map[string]any{"status": "present"}),
	)
	rec, _ := sendPull(t, handler, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID, Cursor: 99})
	if rec.Code != http.StatusConflict {
		t.Fatalf("status = %d, want 409: %s", rec.Code, rec.Body.String())
	}
}

func TestPullValidation(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	for name, body := range map[string]PullRequest{
		"negative cursor": {TenantID: tenantUUID, DeviceID: deviceUUID, Cursor: -1},
		"limit too large": {TenantID: tenantUUID, DeviceID: deviceUUID, Limit: maxPageSize + 1},
	} {
		rec, _ := sendPull(t, handler, body)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("%s: status = %d, want 400", name, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/pull",
		bytesReader([]byte(`{"tenantId":"`+tenantUUID+`","deviceId":"`+deviceUUID+`","cursor":0,"extra":1}`)))
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("unknown field: status = %d, want 400", rec.Code)
	}
}

func TestPullDeniedDeviceAndTenant(t *testing.T) {
	// A store that only accepts a different device.
	handler := newTestServer(t, NewMemoryStore("someone-else\x00not-this-device"), testSigner(t))
	rec, _ := sendPull(t, handler, PullRequest{TenantID: tenantUUID, DeviceID: deviceUUID})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("device: status = %d, want 403", rec.Code)
	}

	okHandler := newTestServer(t, NewMemoryStore(), testSigner(t))
	rec, _ = sendPull(t, okHandler, PullRequest{TenantID: otherUUID, DeviceID: deviceUUID})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("tenant: status = %d, want 403", rec.Code)
	}
}
