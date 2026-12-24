package mail

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestHTTPSenderPostsProviderPayload(t *testing.T) {
	type captured struct {
		auth string
		body httpPayload
		raw  string
	}
	got := captured{}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got.auth = r.Header.Get("Authorization")
		got.body.From = r.Header.Get("X-Not-Used")
		buf := new(bytes.Buffer)
		_, _ = buf.ReadFrom(r.Body)
		got.raw = buf.String()
		_ = json.Unmarshal(buf.Bytes(), &got.body)
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	sender, err := NewHTTPSender(HTTPConfig{
		Endpoint: srv.URL,
		APIKey:   "test-key",
		From:     "CampusCore <no-reply@example.invalid>",
	})
	if err != nil {
		t.Fatalf("sender: %v", err)
	}

	err = sender.Send(context.Background(), Message{
		To:      "admin@example.invalid",
		Subject: "You are invited",
		Text:    "Accept: https://app.example.invalid/invites?token=abc",
	})
	if err != nil {
		t.Fatalf("send: %v", err)
	}

	if got.auth != "Bearer test-key" {
		t.Fatalf("authorization: got %q", got.auth)
	}
	if got.body.Subject != "You are invited" || len(got.body.To) != 1 || got.body.To[0] != "admin@example.invalid" {
		t.Fatalf("payload: %+v", got.body)
	}
	if !strings.Contains(got.body.From, "no-reply@example.invalid") {
		t.Fatalf("from: %q", got.body.From)
	}
}

func TestHTTPSenderRejectsProviderError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusUnprocessableEntity)
	}))
	defer srv.Close()

	sender, err := NewHTTPSender(HTTPConfig{Endpoint: srv.URL, APIKey: "k", From: "f@example.invalid"})
	if err != nil {
		t.Fatalf("sender: %v", err)
	}
	if err := sender.Send(context.Background(), Message{To: "a@example.invalid", Subject: "s"}); !errors.Is(err, ErrDelivery) {
		t.Fatalf("got %v want ErrDelivery", err)
	}
}

func TestHTTPSenderRequiresConfiguration(t *testing.T) {
	if _, err := NewHTTPSender(HTTPConfig{}); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("got %v want ErrNotConfigured", err)
	}
	if _, err := NewHTTPSender(HTTPConfig{Endpoint: "https://example.invalid", APIKey: "k"}); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("missing from: got %v want ErrNotConfigured", err)
	}
}

func TestLogSenderNeverLogsTheAddress(t *testing.T) {
	buf := new(bytes.Buffer)
	logger := slog.New(slog.NewJSONHandler(buf, nil))
	sender := NewLogSender(logger)

	if err := sender.Send(context.Background(), Message{
		To:      "private.person@example.invalid",
		Subject: "You are invited",
		Text:    "token=abc",
	}); err != nil {
		t.Fatalf("send: %v", err)
	}

	out := buf.String()
	if strings.Contains(out, "private.person") || strings.Contains(out, "token=abc") {
		t.Fatalf("log leaks recipient data: %s", out)
	}
	if !strings.Contains(out, "mail suppressed") {
		t.Fatalf("expected a suppression notice: %s", out)
	}
}
