package notify

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

const (
	httpTenant  = "00000000-0000-0000-0000-0000000000a1"
	httpBranch  = "00000000-0000-0000-0000-0000000000b1"
	httpBranch2 = "00000000-0000-0000-0000-0000000000b2"
	httpActor   = "00000000-0000-0000-0000-0000000000c1"
)

type notifyFixedAuth struct{ p *httpx.Principal }

func (a notifyFixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func notifyHandler(t *testing.T, p *httpx.Principal, service *Service) http.Handler {
	t.Helper()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(service, logger)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, logger, notifyFixedAuth{p}, 1<<20)
}

func httpNoticeBody(operation, body string) map[string]any {
	return map[string]any{
		"branchId": httpBranch, "operationId": operation,
		"recipientId": "guardian-1", "deviceToken": "device-1",
		"phone": "+920000000001", "category": "attendance",
		"title": "Attendance notice", "body": body,
		"shortText": "Ayesha Khan was absent in Grade 5-A today.",
	}
}

func sendJSON(t *testing.T, handler http.Handler, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestNotifyHTTPDispatchIdempotencyAndPermissions(t *testing.T) {
	inApp := &fakeProvider{channel: ChannelInApp}
	service := newTestService(t, map[Channel]Provider{ChannelInApp: inApp},
		map[Channel]int64{ChannelPush: 100, ChannelWhatsApp: 500, ChannelSMS: 500},
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 10, ChannelWhatsApp: 20, ChannelSMS: 30}, nil)
	writer := &httpx.Principal{
		Subject: httpActor, TenantID: httpTenant, Branches: []string{httpBranch},
		Permissions: []string{ActionRead, ActionWrite},
	}
	handler := notifyHandler(t, writer, service)

	rec := sendJSON(t, handler, http.MethodPost, "/v1/notices", httpNoticeBody("op-http-1", "Ayesha Khan was absent."))
	if rec.Code != http.StatusCreated {
		t.Fatalf("dispatch status %d: %s", rec.Code, rec.Body.String())
	}
	var first DispatchResult
	if err := json.Unmarshal(rec.Body.Bytes(), &first); err != nil {
		t.Fatal(err)
	}
	if first.Status != DispatchSent || first.Channel != ChannelInApp || len(inApp.calls) != 1 {
		t.Fatalf("result = %+v calls = %d", first, len(inApp.calls))
	}

	// The same operation and payload returns the stored result without sending again.
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices", httpNoticeBody("op-http-1", "Ayesha Khan was absent."))
	if rec.Code != http.StatusCreated {
		t.Fatalf("retry status %d: %s", rec.Code, rec.Body.String())
	}
	if len(inApp.calls) != 1 {
		t.Fatalf("retry sent again: calls=%d", len(inApp.calls))
	}

	// The same operation with other content is a conflict.
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices", httpNoticeBody("op-http-1", "Another notice."))
	if rec.Code != http.StatusConflict || !strings.Contains(rec.Body.String(), "operation_conflict") {
		t.Fatalf("conflict status %d: %s", rec.Code, rec.Body.String())
	}
	if len(inApp.calls) != 1 {
		t.Fatalf("conflict sent again: calls=%d", len(inApp.calls))
	}

	// A reader cannot dispatch or reconcile, but can read the meter.
	reader := &httpx.Principal{
		Subject: httpActor, TenantID: httpTenant, Branches: []string{httpBranch},
		Permissions: []string{ActionRead},
	}
	readerHandler := notifyHandler(t, reader, service)
	rec = sendJSON(t, readerHandler, http.MethodPost, "/v1/notices", httpNoticeBody("op-http-2", "Not allowed."))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("reader dispatch status %d: %s", rec.Code, rec.Body.String())
	}
	rec = sendJSON(t, readerHandler, http.MethodGet, "/v1/notices/meter?branchId="+httpBranch, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("meter status %d: %s", rec.Code, rec.Body.String())
	}
	var usage []Usage
	if err := json.Unmarshal(rec.Body.Bytes(), &usage); err != nil {
		t.Fatal(err)
	}
	if len(usage) != len(Ladder) {
		t.Fatalf("usage rows = %d, want %d", len(usage), len(Ladder))
	}

	// A token for another branch cannot dispatch or read this branch's meter.
	other := &httpx.Principal{
		Subject: httpActor, TenantID: httpTenant, Branches: []string{httpBranch2},
		Permissions: []string{ActionRead, ActionWrite},
	}
	otherHandler := notifyHandler(t, other, service)
	rec = sendJSON(t, otherHandler, http.MethodPost, "/v1/notices", httpNoticeBody("op-http-3", "Other branch."))
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "branch_scope") {
		t.Fatalf("other branch dispatch status %d: %s", rec.Code, rec.Body.String())
	}
	rec = sendJSON(t, otherHandler, http.MethodGet, "/v1/notices/meter?branchId="+httpBranch, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("other branch meter status %d: %s", rec.Code, rec.Body.String())
	}

	// A platform token cannot use tenant notice routes.
	platform := &httpx.Principal{Subject: httpActor, Platform: true, Permissions: []string{"*"}}
	rec = sendJSON(t, notifyHandler(t, platform, service), http.MethodGet, "/v1/notices/meter?branchId="+httpBranch, nil)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "tenant_scope") {
		t.Fatalf("platform meter status %d: %s", rec.Code, rec.Body.String())
	}

	// Invalid month, missing branch and unknown fields are refused.
	rec = sendJSON(t, readerHandler, http.MethodGet, "/v1/notices/meter?branchId="+httpBranch+"&month=2026-13", nil)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad month status %d: %s", rec.Code, rec.Body.String())
	}
	rec = sendJSON(t, readerHandler, http.MethodGet, "/v1/notices/meter", nil)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("missing branch status %d: %s", rec.Code, rec.Body.String())
	}
	badBody := httpNoticeBody("op-http-4", "Unknown field.")
	badBody["tenantId"] = "forged"
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices", badBody)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("unknown field status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestNotifyHTTPReconcileAndProviderErrorPrivacy(t *testing.T) {
	inApp := &fakeProvider{channel: ChannelInApp, sendErr: errors.New("no app session")}
	push := &fakeProvider{channel: ChannelPush}
	service := newTestService(t, map[Channel]Provider{ChannelInApp: inApp, ChannelPush: push},
		map[Channel]int64{ChannelPush: 200}, map[Channel]int64{ChannelInApp: 0, ChannelPush: 50}, nil)
	writer := &httpx.Principal{
		Subject: httpActor, TenantID: httpTenant, Branches: []string{httpBranch},
		Permissions: []string{ActionRead, ActionWrite},
	}
	handler := notifyHandler(t, writer, service)

	rec := sendJSON(t, handler, http.MethodPost, "/v1/notices", httpNoticeBody("op-rec-http", "Ayesha Khan was absent."))
	if rec.Code != http.StatusCreated {
		t.Fatalf("dispatch status %d: %s", rec.Code, rec.Body.String())
	}
	var result DispatchResult
	if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if result.Channel != ChannelPush || len(push.calls) != 1 {
		t.Fatalf("result = %+v calls = %d", result, len(push.calls))
	}
	if push.calls[0].Phone != "" || push.calls[0].DeviceToken != "device-1" {
		t.Fatalf("push call shared unrelated contact fields: %+v", push.calls[0])
	}
	messageID := push.calls[0].IdempotencyKey
	for _, attempt := range result.Attempts {
		if attempt.Channel == ChannelPush {
			messageID = attempt.ProviderMessageID
		}
	}

	push.reconcileState = ProviderResult{Status: AttemptDelivered, ActualCostMinor: int64Ptr(65)}
	body := map[string]any{"branchId": httpBranch, "providerMessageId": messageID}
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices/reconcile", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("reconcile status %d: %s", rec.Code, rec.Body.String())
	}
	var attempt Attempt
	if err := json.Unmarshal(rec.Body.Bytes(), &attempt); err != nil {
		t.Fatal(err)
	}
	if attempt.Status != AttemptDelivered || attempt.CostMinor != 65 {
		t.Fatalf("attempt = %+v", attempt)
	}

	// Another branch token cannot reconcile this attempt.
	other := &httpx.Principal{
		Subject: httpActor, TenantID: httpTenant, Branches: []string{httpBranch2},
		Permissions: []string{ActionWrite},
	}
	rec = sendJSON(t, notifyHandler(t, other, service), http.MethodPost, "/v1/notices/reconcile", body)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("other branch reconcile status %d: %s", rec.Code, rec.Body.String())
	}

	// Unknown provider message id is 404.
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices/reconcile",
		map[string]any{"branchId": httpBranch, "providerMessageId": "missing"})
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing reconcile status %d: %s", rec.Code, rec.Body.String())
	}

	// A provider failure is 502 and never repeats provider text that may hold PII.
	push.reconcileErr = errors.New("provider failed for +920000000001")
	rec = sendJSON(t, handler, http.MethodPost, "/v1/notices/reconcile", body)
	if rec.Code != http.StatusBadGateway || !strings.Contains(rec.Body.String(), "provider_error") {
		t.Fatalf("provider error status %d: %s", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), "+920000000001") {
		t.Fatalf("provider error leaked contact detail: %s", rec.Body.String())
	}
}
