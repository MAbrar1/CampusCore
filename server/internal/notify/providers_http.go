package notify

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

// HTTPConfig configures one HTTP provider adapter for push, WhatsApp or SMS.
// SendURL receives a POST; ReconcileURL is a template that must contain {id}.
type HTTPConfig struct {
	Channel      Channel
	SendURL      string
	ReconcileURL string
	APIKey       string
	Client       *http.Client
	Timeout      time.Duration
}

// HTTPProvider calls a provider's HTTP API. It sends the stable idempotency
// key in the Idempotency-Key header, uses the API key as a bearer token, and
// never includes response bodies, keys or recipient data in its errors.
type HTTPProvider struct {
	channel      Channel
	sendURL      string
	reconcileURL string
	apiKey       string
	client       *http.Client
}

// NewHTTPProvider validates the configuration and returns an adapter.
func NewHTTPProvider(cfg HTTPConfig) (*HTTPProvider, error) {
	switch cfg.Channel {
	case ChannelPush, ChannelWhatsApp, ChannelSMS:
	default:
		return nil, fmt.Errorf("%w: HTTP provider channel must be push, whatsapp or sms", ErrInvalid)
	}
	sendURL, err := parseHTTPURL(cfg.SendURL)
	if err != nil {
		return nil, err
	}
	reconcileURL, err := parseHTTPURL(cfg.ReconcileURL)
	if err != nil {
		return nil, err
	}
	if !strings.Contains(reconcileURL, "{id}") {
		return nil, fmt.Errorf("%w: reconcile URL must contain {id}", ErrInvalid)
	}
	client := cfg.Client
	if client == nil {
		timeout := cfg.Timeout
		if timeout <= 0 {
			timeout = 10 * time.Second
		}
		client = &http.Client{Timeout: timeout}
	}
	return &HTTPProvider{
		channel: cfg.Channel, sendURL: sendURL, reconcileURL: reconcileURL,
		apiKey: strings.TrimSpace(cfg.APIKey), client: client,
	}, nil
}

func parseHTTPURL(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", fmt.Errorf("%w: provider URL is required", ErrInvalid)
	}
	parsed, err := url.Parse(trimmed)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
		return "", fmt.Errorf("%w: provider URL must be http or https", ErrInvalid)
	}
	return trimmed, nil
}

type httpSendRequest struct {
	Channel     Channel `json:"channel"`
	RecipientID string  `json:"recipientId"`
	Phone       string  `json:"phone,omitempty"`
	DeviceToken string  `json:"deviceToken,omitempty"`
	Title       string  `json:"title,omitempty"`
	Text        string  `json:"text"`
	CostMinor   int64   `json:"costMinor"`
	Currency    string  `json:"currency"`
}

type httpProviderResponse struct {
	MessageID string `json:"messageId"`
	Status    string `json:"status"`
	CostMinor *int64 `json:"costMinor"`
}

const maxProviderResponseBytes = 1 << 20

func (p *HTTPProvider) do(ctx context.Context, method, endpoint string, body []byte, idempotencyKey string) (ProviderResult, error) {
	request, err := http.NewRequestWithContext(ctx, method, endpoint, bytes.NewReader(body))
	if err != nil {
		return ProviderResult{}, fmt.Errorf("%w: %s", ErrProvider, p.channel)
	}
	request.Header.Set("Accept", "application/json")
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if idempotencyKey != "" {
		request.Header.Set("Idempotency-Key", idempotencyKey)
	}
	if p.apiKey != "" {
		request.Header.Set("Authorization", "Bearer "+p.apiKey)
	}
	response, err := p.client.Do(request)
	if err != nil {
		// Do not repeat the transport error: it can include the endpoint URL.
		return ProviderResult{}, fmt.Errorf("%w: %s", ErrProvider, p.channel)
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode > 299 {
		_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, maxProviderResponseBytes))
		return ProviderResult{}, fmt.Errorf("%w: %s http %d", ErrProvider, p.channel, response.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(response.Body, maxProviderResponseBytes+1))
	if err != nil || len(raw) > maxProviderResponseBytes {
		return ProviderResult{}, fmt.Errorf("%w: %s response unreadable", ErrProvider, p.channel)
	}
	var decoded httpProviderResponse
	if err := json.Unmarshal(raw, &decoded); err != nil {
		return ProviderResult{}, fmt.Errorf("%w: %s response is not JSON", ErrBadProvider, p.channel)
	}
	if strings.TrimSpace(decoded.MessageID) == "" {
		return ProviderResult{}, fmt.Errorf("%w: %s returned no message id", ErrBadProvider, p.channel)
	}
	status := AttemptStatus(strings.TrimSpace(decoded.Status))
	if status == "" {
		status = AttemptAccepted
	}
	if !validReconciledStatus(status) {
		return ProviderResult{}, fmt.Errorf("%w: %s returned unknown status", ErrBadProvider, p.channel)
	}
	if decoded.CostMinor != nil && *decoded.CostMinor < 0 {
		return ProviderResult{}, fmt.Errorf("%w: %s returned a negative cost", ErrBadProvider, p.channel)
	}
	return ProviderResult{
		ProviderMessageID: strings.TrimSpace(decoded.MessageID),
		Status:            status,
		ActualCostMinor:   decoded.CostMinor,
	}, nil
}

// Send posts one provider call with its stable idempotency key.
func (p *HTTPProvider) Send(ctx context.Context, call ProviderCall) (ProviderResult, error) {
	if call.Channel != p.channel {
		return ProviderResult{}, fmt.Errorf("%w: channel mismatch", ErrInvalid)
	}
	if strings.TrimSpace(call.IdempotencyKey) == "" {
		return ProviderResult{}, fmt.Errorf("%w: idempotency key is required", ErrInvalid)
	}
	payload, err := json.Marshal(httpSendRequest{
		Channel: call.Channel, RecipientID: call.RecipientID,
		Phone: call.Phone, DeviceToken: call.DeviceToken,
		Title: call.Title, Text: call.Text,
		CostMinor: call.CostMinor, Currency: call.Currency,
	})
	if err != nil {
		return ProviderResult{}, fmt.Errorf("%w: cannot encode provider request", ErrInvalid)
	}
	return p.do(ctx, http.MethodPost, p.sendURL, payload, call.IdempotencyKey)
}

// Reconcile fetches the provider's latest status and actual cost for one id.
func (p *HTTPProvider) Reconcile(ctx context.Context, providerMessageID string) (ProviderResult, error) {
	id := strings.TrimSpace(providerMessageID)
	if id == "" {
		return ProviderResult{}, fmt.Errorf("%w: provider message id is required", ErrInvalid)
	}
	endpoint := strings.ReplaceAll(p.reconcileURL, "{id}", url.PathEscape(id))
	result, err := p.do(ctx, http.MethodGet, endpoint, nil, "")
	if err != nil {
		return ProviderResult{}, err
	}
	if result.ProviderMessageID != id {
		return ProviderResult{}, fmt.Errorf("%w: %s reconciled another message", ErrBadProvider, p.channel)
	}
	return result, nil
}

var _ Provider = (*HTTPProvider)(nil)

// InAppMessage is one stored in-app inbox record.
type InAppMessage struct {
	ProviderMessageID string
	RecipientID       string
	Title             string
	Text              string
}

// InAppProvider stores the full notice for the in-app inbox. It is the only
// adapter that receives the full title and body.
type InAppProvider struct {
	mu       sync.Mutex
	messages map[string]InAppMessage
}

// NewInAppProvider returns an in-app inbox adapter.
func NewInAppProvider() *InAppProvider {
	return &InAppProvider{messages: make(map[string]InAppMessage)}
}

// Send records the notice and returns a stable message id.
func (p *InAppProvider) Send(ctx context.Context, call ProviderCall) (ProviderResult, error) {
	if err := ctx.Err(); err != nil {
		return ProviderResult{}, err
	}
	if call.Channel != ChannelInApp {
		return ProviderResult{}, fmt.Errorf("%w: channel mismatch", ErrInvalid)
	}
	if strings.TrimSpace(call.RecipientID) == "" || strings.TrimSpace(call.IdempotencyKey) == "" {
		return ProviderResult{}, fmt.Errorf("%w: recipient and idempotency key are required", ErrInvalid)
	}
	id := "inapp-" + stableID(call.IdempotencyKey)
	message := InAppMessage{
		ProviderMessageID: id, RecipientID: strings.TrimSpace(call.RecipientID),
		Title: call.Title, Text: call.Text,
	}
	p.mu.Lock()
	p.messages[id] = message
	p.mu.Unlock()
	return ProviderResult{ProviderMessageID: id, Status: AttemptDelivered}, nil
}

// Reconcile returns the stored in-app message as delivered.
func (p *InAppProvider) Reconcile(ctx context.Context, providerMessageID string) (ProviderResult, error) {
	if err := ctx.Err(); err != nil {
		return ProviderResult{}, err
	}
	p.mu.Lock()
	_, ok := p.messages[strings.TrimSpace(providerMessageID)]
	p.mu.Unlock()
	if !ok {
		return ProviderResult{}, fmt.Errorf("%w: in-app message not found", ErrNotFound)
	}
	return ProviderResult{ProviderMessageID: strings.TrimSpace(providerMessageID), Status: AttemptDelivered}, nil
}

// Messages returns a copy of the stored inbox messages.
func (p *InAppProvider) Messages() []InAppMessage {
	p.mu.Lock()
	defer p.mu.Unlock()
	out := make([]InAppMessage, 0, len(p.messages))
	for _, message := range p.messages {
		out = append(out, message)
	}
	return out
}

func stableID(seed string) string {
	sum := sha256.Sum256([]byte(seed))
	return hex.EncodeToString(sum[:12])
}

var _ Provider = (*InAppProvider)(nil)
