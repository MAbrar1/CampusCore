// Package mail sends transactional email through a provider-agnostic HTTP endpoint.
// The default endpoint shape is Resend's (`POST /emails` with a bearer key), which also
// covers any compatible relay; when no provider is configured a log-only sender keeps
// development honest instead of pretending the message was delivered.
package mail

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"
)

var (
	ErrNotConfigured = errors.New("mail: provider not configured")
	ErrDelivery      = errors.New("mail: delivery failed")
)

// Message is one transactional email. The body never contains a credential beyond the
// invite link that the recipient is meant to receive.
type Message struct {
	To      string
	Subject string
	Text    string
	HTML    string
}

// Sender delivers a message or returns an error.
type Sender interface {
	Send(ctx context.Context, m Message) error
}

// HTTPConfig configures a provider endpoint.
type HTTPConfig struct {
	Endpoint string // e.g. https://api.resend.com/emails
	APIKey   string
	From     string // verified sender, e.g. "CampusCore <no-reply@example.com>"
	ReplyTo  string
	Timeout  time.Duration
	Client   *http.Client
}

// HTTPSender posts JSON to a transactional email API.
type HTTPSender struct {
	endpoint string
	apiKey   string
	from     string
	replyTo  string
	client   *http.Client
}

func NewHTTPSender(cfg HTTPConfig) (*HTTPSender, error) {
	endpoint := strings.TrimSpace(cfg.Endpoint)
	apiKey := strings.TrimSpace(cfg.APIKey)
	from := strings.TrimSpace(cfg.From)
	if endpoint == "" || apiKey == "" || from == "" {
		return nil, fmt.Errorf("%w: endpoint, API key and from address are required", ErrNotConfigured)
	}
	client := cfg.Client
	if client == nil {
		timeout := cfg.Timeout
		if timeout <= 0 {
			timeout = 10 * time.Second
		}
		client = &http.Client{Timeout: timeout}
	}
	return &HTTPSender{
		endpoint: endpoint,
		apiKey:   apiKey,
		from:     from,
		replyTo:  strings.TrimSpace(cfg.ReplyTo),
		client:   client,
	}, nil
}

type httpPayload struct {
	From    string   `json:"from"`
	To      []string `json:"to"`
	Subject string   `json:"subject"`
	Text    string   `json:"text,omitempty"`
	HTML    string   `json:"html,omitempty"`
	ReplyTo string   `json:"reply_to,omitempty"`
}

func (s *HTTPSender) Send(ctx context.Context, m Message) error {
	to := strings.TrimSpace(m.To)
	if to == "" {
		return fmt.Errorf("%w: recipient is required", ErrDelivery)
	}
	if strings.TrimSpace(m.Subject) == "" {
		return fmt.Errorf("%w: subject is required", ErrDelivery)
	}

	body, err := json.Marshal(httpPayload{
		From:    s.from,
		To:      []string{to},
		Subject: m.Subject,
		Text:    m.Text,
		HTML:    m.HTML,
		ReplyTo: s.replyTo,
	})
	if err != nil {
		return fmt.Errorf("%w: encode: %v", ErrDelivery, err)
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.endpoint, bytes.NewReader(body))
	if err != nil {
		return fmt.Errorf("%w: request: %v", ErrDelivery, err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+s.apiKey)

	resp, err := s.client.Do(req)
	if err != nil {
		// The error text can include the URL but never the key or the body.
		return fmt.Errorf("%w: transport", ErrDelivery)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<16))

	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return fmt.Errorf("%w: provider returned %d", ErrDelivery, resp.StatusCode)
	}
	return nil
}

// LogSender records that a message would have been sent, without the recipient address.
// It is the default when no provider is configured, so a missing key never silently
// swallows an invite.
type LogSender struct {
	Logger *slog.Logger
}

func NewLogSender(l *slog.Logger) *LogSender { return &LogSender{Logger: l} }

func (s *LogSender) Send(_ context.Context, m Message) error {
	log := s.Logger
	if log == nil {
		log = slog.Default()
	}
	// Subject only: no address, no body, no token.
	log.Info("mail suppressed: no provider configured", "subject", m.Subject)
	return nil
}
