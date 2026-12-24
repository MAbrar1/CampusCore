package notify

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestHTTPProviderSendsWithHeadersAndReconciles(t *testing.T) {
	var gotAuth, gotKey string
	var gotBody httpSendRequest
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/send":
			if r.Method != http.MethodPost {
				t.Errorf("send method = %s", r.Method)
			}
			gotAuth = r.Header.Get("Authorization")
			gotKey = r.Header.Get("Idempotency-Key")
			if err := json.NewDecoder(r.Body).Decode(&gotBody); err != nil {
				t.Errorf("decode send: %v", err)
			}
			_, _ = w.Write([]byte(`{"messageId":"push-1","status":"sent","costMinor":18}`))
		case "/reconcile/push-1":
			_, _ = w.Write([]byte(`{"messageId":"push-1","status":"delivered","costMinor":21}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	provider, err := NewHTTPProvider(HTTPConfig{
		Channel: ChannelPush, SendURL: server.URL + "/send",
		ReconcileURL: server.URL + "/reconcile/{id}", APIKey: "test-api-key",
	})
	if err != nil {
		t.Fatalf("new provider: %v", err)
	}
	cost := int64(15)
	result, err := provider.Send(context.Background(), ProviderCall{
		Channel: ChannelPush, IdempotencyKey: "tenant:op:push",
		RecipientID: "guardian-1", DeviceToken: "device-token-1",
		Title: PushTitle, Text: PushText, CostMinor: cost, Currency: "PKR",
	})
	if err != nil {
		t.Fatalf("send: %v", err)
	}
	if result.ProviderMessageID != "push-1" || result.Status != AttemptSent ||
		result.ActualCostMinor == nil || *result.ActualCostMinor != 18 {
		t.Fatalf("send result = %+v", result)
	}
	if gotAuth != "Bearer test-api-key" || gotKey != "tenant:op:push" {
		t.Fatalf("headers auth=%q key=%q", gotAuth, gotKey)
	}
	if gotBody.Channel != ChannelPush || gotBody.DeviceToken != "device-token-1" ||
		gotBody.Phone != "" || gotBody.Title != PushTitle || gotBody.Text != PushText ||
		gotBody.CostMinor != 15 || gotBody.Currency != "PKR" {
		t.Fatalf("send body = %+v", gotBody)
	}

	reconciled, err := provider.Reconcile(context.Background(), "push-1")
	if err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	if reconciled.Status != AttemptDelivered || reconciled.ActualCostMinor == nil || *reconciled.ActualCostMinor != 21 {
		t.Fatalf("reconcile result = %+v", reconciled)
	}
}

func TestHTTPProviderErrorsDoNotLeakBodyOrKey(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/fail":
			w.WriteHeader(http.StatusBadGateway)
			_, _ = w.Write([]byte(`{"error":"recipient +920000000001 failed with secret-key"}`))
		case "/unknown":
			_, _ = w.Write([]byte(`{"messageId":"m1","status":"queued"}`))
		case "/nomessage":
			_, _ = w.Write([]byte(`{"status":"sent"}`))
		case "/other/sms-1":
			_, _ = w.Write([]byte(`{"messageId":"different","status":"sent"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	sendTo := func(path string) error {
		provider, err := NewHTTPProvider(HTTPConfig{
			Channel: ChannelSMS, SendURL: server.URL + path,
			ReconcileURL: server.URL + "/other/{id}", APIKey: "secret-key",
		})
		if err != nil {
			t.Fatalf("new provider: %v", err)
		}
		_, err = provider.Send(context.Background(), ProviderCall{
			Channel: ChannelSMS, IdempotencyKey: "tenant:op:sms",
			RecipientID: "guardian-1", Phone: "+920000000001", Text: "Minimal notice",
		})
		return err
	}
	if err := sendTo("/fail"); !errors.Is(err, ErrProvider) {
		t.Fatalf("fail send = %v, want ErrProvider", err)
	} else if strings.Contains(err.Error(), "920000000001") || strings.Contains(err.Error(), "secret-key") {
		t.Fatalf("error leaked recipient or key: %v", err)
	}
	if err := sendTo("/unknown"); !errors.Is(err, ErrBadProvider) {
		t.Fatalf("unknown status = %v, want ErrBadProvider", err)
	}
	if err := sendTo("/nomessage"); !errors.Is(err, ErrBadProvider) {
		t.Fatalf("missing message id = %v, want ErrBadProvider", err)
	}

	provider, err := NewHTTPProvider(HTTPConfig{
		Channel: ChannelSMS, SendURL: server.URL + "/fail",
		ReconcileURL: server.URL + "/other/{id}", APIKey: "secret-key",
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := provider.Reconcile(context.Background(), "sms-1"); !errors.Is(err, ErrBadProvider) {
		t.Fatalf("reconcile wrong id = %v, want ErrBadProvider", err)
	}
}

func TestHTTPProviderConfigValidation(t *testing.T) {
	cases := []HTTPConfig{
		{Channel: ChannelInApp, SendURL: "https://example.invalid/send", ReconcileURL: "https://example.invalid/{id}"},
		{Channel: ChannelPush, SendURL: "", ReconcileURL: "https://example.invalid/{id}"},
		{Channel: ChannelPush, SendURL: "ftp://example.invalid/send", ReconcileURL: "https://example.invalid/{id}"},
		{Channel: ChannelPush, SendURL: "https://example.invalid/send", ReconcileURL: "https://example.invalid/lookup"},
	}
	for i, cfg := range cases {
		if _, err := NewHTTPProvider(cfg); !errors.Is(err, ErrInvalid) {
			t.Fatalf("case %d = %v, want ErrInvalid", i, err)
		}
	}
}

func TestInAppProviderStoresFullNoticeAndIsIdempotent(t *testing.T) {
	provider := NewInAppProvider()
	call := ProviderCall{
		Channel: ChannelInApp, IdempotencyKey: "tenant:op:in_app",
		RecipientID: "guardian-1", Title: "Attendance notice", Text: "Ayesha Khan was absent today.",
	}
	first, err := provider.Send(context.Background(), call)
	if err != nil {
		t.Fatalf("send: %v", err)
	}
	second, err := provider.Send(context.Background(), call)
	if err != nil {
		t.Fatalf("repeat send: %v", err)
	}
	if first.ProviderMessageID == "" || first.ProviderMessageID != second.ProviderMessageID {
		t.Fatalf("in-app ids = %q %q", first.ProviderMessageID, second.ProviderMessageID)
	}
	if first.Status != AttemptDelivered {
		t.Fatalf("in-app status = %q", first.Status)
	}
	messages := provider.Messages()
	if len(messages) != 1 || messages[0].Title != call.Title || messages[0].Text != call.Text {
		t.Fatalf("in-app messages = %+v", messages)
	}
	reconciled, err := provider.Reconcile(context.Background(), first.ProviderMessageID)
	if err != nil || reconciled.Status != AttemptDelivered {
		t.Fatalf("reconcile = %+v err %v", reconciled, err)
	}
	if _, err := provider.Reconcile(context.Background(), "missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing in-app reconcile = %v", err)
	}
}
