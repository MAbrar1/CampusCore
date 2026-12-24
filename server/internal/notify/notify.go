// Package notify implements the notices and notification ladder (DAY-06,
// G-01, G-02 and G-03).
//
// A notice tries the cheapest channel first: in-app, then push, then WhatsApp
// share, then SMS. Each channel has a monthly cost cap in integer minor units.
// A cap stops the ladder before any more expensive channel is called. The push
// text is a fixed pointer with no student detail; the in-app notice holds the
// record. Providers receive a stable idempotency key and can be reconciled.
package notify

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// Channel is one delivery channel on the ladder.
type Channel string

const (
	ChannelInApp    Channel = "in_app"
	ChannelPush     Channel = "push"
	ChannelWhatsApp Channel = "whatsapp"
	ChannelSMS      Channel = "sms"
)

// Ladder is the ordered list of channels, cheapest first.
var Ladder = []Channel{ChannelInApp, ChannelPush, ChannelWhatsApp, ChannelSMS}

// AttemptStatus is the state of one channel attempt.
type AttemptStatus string

const (
	AttemptAccepted  AttemptStatus = "accepted"
	AttemptSent      AttemptStatus = "sent"
	AttemptDelivered AttemptStatus = "delivered"
	AttemptFailed    AttemptStatus = "failed"
	AttemptBlocked   AttemptStatus = "blocked"
)

// DispatchStatus is the overall result of one notice dispatch.
type DispatchStatus string

const (
	DispatchSent    DispatchStatus = "sent"
	DispatchBlocked DispatchStatus = "blocked"
	DispatchFailed  DispatchStatus = "failed"
)

// PushTitle and PushText are the only lock-screen text for a push. They never
// carry a student name, class, mark, fee or any other detail.
const (
	PushTitle = "New school notice"
	PushText  = "Open the school app to read it."
)

// MaxShortTextRunes caps the minimal text used for WhatsApp share and SMS.
const MaxShortTextRunes = 160

// DefaultShortText is used when a notice gives no short text.
const DefaultShortText = "You have a new school notice. Open the app for details."

var (
	ErrInvalid     = errors.New("notify: invalid request")
	ErrConflict    = errors.New("notify: operation id was used for another notice")
	ErrNotFound    = errors.New("notify: attempt not found")
	ErrNotReady    = errors.New("notify: provider is not configured")
	ErrBadProvider = errors.New("notify: provider returned an invalid result")
	ErrProvider    = errors.New("notify: provider request failed")
)

// Recipient names one guardian or staff inbox. A recipient id is the internal
// inbox key; phone and device token are only handed to their own provider.
type Recipient struct {
	ID          string
	Phone       string
	DeviceToken string
}

// Notice is one notice to reach one recipient. Title and Body are for the
// in-app record. ShortText is the minimal message for WhatsApp and SMS; when
// empty a generic sentence is used.
type Notice struct {
	TenantID    string
	BranchID    string
	OperationID string
	Recipient   Recipient
	Category    string
	Title       string
	Body        string
	ShortText   string
}

// ProviderCall is one adapter request. IdempotencyKey is stable for a retry of
// the same notice on the same channel.
type ProviderCall struct {
	Channel        Channel
	IdempotencyKey string
	RecipientID    string
	Phone          string
	DeviceToken    string
	Title          string
	Text           string
	CostMinor      int64
	Currency       string
}

// ProviderResult is what an adapter reports for a send or a reconciliation.
// A nil ActualCostMinor keeps the configured unit cost.
type ProviderResult struct {
	ProviderMessageID string
	Status            AttemptStatus
	ActualCostMinor   *int64
}

// Provider is a channel adapter. Send must treat IdempotencyKey as a durable
// key. Reconcile returns the latest delivery state and actual cost.
type Provider interface {
	Send(ctx context.Context, call ProviderCall) (ProviderResult, error)
	Reconcile(ctx context.Context, providerMessageID string) (ProviderResult, error)
}

// Attempt is one channel try in a dispatch result.
type Attempt struct {
	Channel           Channel       `json:"channel"`
	Status            AttemptStatus `json:"status"`
	ProviderMessageID string        `json:"providerMessageId,omitempty"`
	CostMinor         int64         `json:"costMinor"`
}

// DispatchResult is the stored result of one notice. Repeating the operation
// id returns the same result without sending again.
type DispatchResult struct {
	OperationID string         `json:"operationId"`
	Status      DispatchStatus `json:"status"`
	Channel     Channel        `json:"channel,omitempty"`
	Attempts    []Attempt      `json:"attempts"`
}

// Usage is the monthly cost meter for one channel.
type Usage struct {
	Channel        Channel `json:"channel"`
	Currency       string  `json:"currency"`
	CapMinor       int64   `json:"capMinor"`
	SpentMinor     int64   `json:"spentMinor"`
	RemainingMinor int64   `json:"remainingMinor"`
}

// StoredAttempt is one attempt with the tenant, branch and budget month that
// own it. It is internal state; JSON only exposes the Attempt.
type StoredAttempt struct {
	TenantID string
	BranchID string
	Month    string
	Attempt
}

// DispatchRecord is the durable state of one dispatch operation. When Attempt
// is not nil, the store saves the dispatch and the accepted attempt together.
type DispatchRecord struct {
	TenantID    string
	BranchID    string
	OperationID string
	Fingerprint string
	Month       string
	Result      DispatchResult
	Attempt     *Attempt
}

// Store persists dispatches, accepted attempts and reconciliation updates.
// Spent sums accepted attempt costs for the tenant, budget month and channel.
type Store interface {
	FindDispatch(ctx context.Context, tenantID, branchID, operationID string) (DispatchRecord, bool, error)
	SaveDispatch(ctx context.Context, record DispatchRecord) error
	Spent(ctx context.Context, tenantID, month string, channel Channel) (int64, error)
	GetAttempt(ctx context.Context, tenantID, branchID, providerMessageID string) (StoredAttempt, bool, error)
	UpdateAttempt(ctx context.Context, tenantID, branchID, providerMessageID string, status AttemptStatus, costMinor int64) (StoredAttempt, error)
}

// Config sets the currency, monthly caps and estimated unit costs per channel.
// MonthlyCaps is the cap for each channel; a missing or zero cap with a paid
// channel stops that channel. UnitCosts are integer minor units per send.
type Config struct {
	Currency    string
	MonthlyCaps map[Channel]int64
	UnitCosts   map[Channel]int64
	Now         func() time.Time
}

// Service runs the ladder over adapters and a store.
type Service struct {
	store     Store
	providers map[Channel]Provider
	caps      map[Channel]int64
	costs     map[Channel]int64
	currency  string
	now       func() time.Time

	locksMu sync.Mutex
	locks   map[string]*sync.Mutex
}

// tenantLock serialises dispatches and reconciliations for one tenant. That
// keeps the monthly cost cap check, spend update and operation retry atomic.
func (s *Service) tenantLock(tenant string) *sync.Mutex {
	s.locksMu.Lock()
	defer s.locksMu.Unlock()
	lock, ok := s.locks[tenant]
	if !ok {
		lock = &sync.Mutex{}
		s.locks[tenant] = lock
	}
	return lock
}

// NewService validates the configuration and copies the cap and cost maps.
// A nil provider for a channel simply skips that channel.
func NewService(store Store, providers map[Channel]Provider, cfg Config) (*Service, error) {
	if store == nil {
		return nil, fmt.Errorf("%w: store is required", ErrInvalid)
	}
	currency := strings.ToUpper(strings.TrimSpace(cfg.Currency))
	if currency == "" {
		currency = "PKR"
	}
	if len(currency) != 3 {
		return nil, fmt.Errorf("%w: currency must be a three-letter code", ErrInvalid)
	}
	caps := make(map[Channel]int64, len(Ladder))
	costs := make(map[Channel]int64, len(Ladder))
	for _, channel := range Ladder {
		capMinor := cfg.MonthlyCaps[channel]
		costMinor := cfg.UnitCosts[channel]
		if capMinor < 0 || costMinor < 0 {
			return nil, fmt.Errorf("%w: cap and cost for %s must not be negative", ErrInvalid, channel)
		}
		caps[channel] = capMinor
		costs[channel] = costMinor
	}
	copied := make(map[Channel]Provider, len(Ladder))
	for _, channel := range Ladder {
		if provider := providers[channel]; provider != nil {
			copied[channel] = provider
		}
	}
	now := cfg.Now
	if now == nil {
		now = time.Now
	}
	return &Service{
		store: store, providers: copied, caps: caps, costs: costs,
		currency: currency, now: now, locks: make(map[string]*sync.Mutex),
	}, nil
}

func (s *Service) month() string {
	return s.now().UTC().Format("2006-01")
}

func validateNotice(n Notice) error {
	fields := []struct {
		name  string
		value string
	}{
		{"tenantId", n.TenantID}, {"branchId", n.BranchID},
		{"operationId", n.OperationID}, {"recipient.id", n.Recipient.ID},
		{"title", n.Title},
	}
	for _, field := range fields {
		if strings.TrimSpace(field.value) == "" {
			return fmt.Errorf("%w: %s is required", ErrInvalid, field.name)
		}
	}
	return nil
}

func fingerprint(n Notice) string {
	parts := []string{
		strings.TrimSpace(n.TenantID), strings.TrimSpace(n.BranchID),
		strings.TrimSpace(n.OperationID), strings.TrimSpace(n.Recipient.ID),
		strings.TrimSpace(n.Recipient.Phone), strings.TrimSpace(n.Recipient.DeviceToken),
		strings.TrimSpace(n.Category), strings.TrimSpace(n.Title),
		strings.TrimSpace(n.Body), strings.TrimSpace(n.ShortText),
	}
	hash := sha256.New()
	for _, part := range parts {
		_, _ = hash.Write([]byte(part))
		_, _ = hash.Write([]byte{0})
	}
	return hex.EncodeToString(hash.Sum(nil))
}

// MinimalText returns the short, single-line message for WhatsApp and SMS.
func MinimalText(n Notice) string {
	text := strings.Join(strings.Fields(n.ShortText), " ")
	if text == "" {
		text = DefaultShortText
	}
	if utf8.RuneCountInString(text) > MaxShortTextRunes {
		runes := []rune(text)
		text = strings.TrimSpace(string(runes[:MaxShortTextRunes]))
	}
	return text
}

func callFor(channel Channel, n Notice, operationID, tenantID, currency string) ProviderCall {
	call := ProviderCall{
		Channel:        channel,
		IdempotencyKey: tenantID + ":" + operationID + ":" + string(channel),
		RecipientID:    strings.TrimSpace(n.Recipient.ID),
		CostMinor:      0,
		Currency:       currency,
	}
	switch channel {
	case ChannelInApp:
		call.Title = strings.TrimSpace(n.Title)
		call.Text = strings.TrimSpace(n.Body)
	case ChannelPush:
		// The lock-screen text is fixed and never includes notice detail.
		call.Title = PushTitle
		call.Text = PushText
		call.DeviceToken = strings.TrimSpace(n.Recipient.DeviceToken)
	case ChannelWhatsApp, ChannelSMS:
		call.Text = MinimalText(n)
		call.Phone = strings.TrimSpace(n.Recipient.Phone)
	}
	return call
}

// Dispatch tries the ladder for one notice. A retry with the same operation
// id returns the stored result; the same id with another notice is a conflict.
// A monthly cost cap stops the ladder before the capped channel is called.
func (s *Service) Dispatch(ctx context.Context, notice Notice) (DispatchResult, error) {
	if s == nil || s.store == nil {
		return DispatchResult{}, ErrNotReady
	}
	if err := validateNotice(notice); err != nil {
		return DispatchResult{}, err
	}
	tenant := strings.TrimSpace(notice.TenantID)
	operation := strings.TrimSpace(notice.OperationID)
	payloadHash := fingerprint(notice)

	lock := s.tenantLock(tenant)
	lock.Lock()
	defer lock.Unlock()

	branch := strings.TrimSpace(notice.BranchID)
	if existing, ok, err := s.store.FindDispatch(ctx, tenant, branch, operation); err != nil {
		return DispatchResult{}, err
	} else if ok {
		if existing.Fingerprint != payloadHash {
			return DispatchResult{}, ErrConflict
		}
		return cloneDispatch(existing.Result), nil
	}

	month := s.month()
	result := DispatchResult{OperationID: operation, Attempts: make([]Attempt, 0, len(Ladder))}
	saveResult := func(attempt *Attempt) error {
		return s.store.SaveDispatch(ctx, DispatchRecord{
			TenantID: tenant, BranchID: branch, OperationID: operation,
			Fingerprint: payloadHash, Month: month, Result: result, Attempt: attempt,
		})
	}
	for _, channel := range Ladder {
		cost := s.costs[channel]
		capMinor := s.caps[channel]
		spent, err := s.store.Spent(ctx, tenant, month, channel)
		if err != nil {
			return DispatchResult{}, err
		}
		if spent+cost > capMinor {
			result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptBlocked})
			result.Status = DispatchBlocked
			result.Channel = channel
			if err := saveResult(nil); err != nil {
				return DispatchResult{}, err
			}
			return cloneDispatch(result), nil
		}
		provider, ok := s.providers[channel]
		if !ok {
			result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptFailed})
			continue
		}
		call := callFor(channel, notice, operation, tenant, s.currency)
		call.CostMinor = cost
		sent, err := provider.Send(ctx, call)
		if err != nil {
			result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptFailed})
			continue
		}
		status := sent.Status
		if status == "" {
			status = AttemptAccepted
		}
		actual := cost
		if sent.ActualCostMinor != nil {
			if *sent.ActualCostMinor < 0 {
				result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptFailed})
				continue
			}
			actual = *sent.ActualCostMinor
		}
		if status == AttemptFailed || status == AttemptBlocked || !validReconciledStatus(status) {
			result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptFailed})
			continue
		}
		if strings.TrimSpace(sent.ProviderMessageID) == "" {
			result.Attempts = append(result.Attempts, Attempt{Channel: channel, Status: AttemptFailed})
			continue
		}
		attempt := Attempt{
			Channel: channel, Status: status,
			ProviderMessageID: strings.TrimSpace(sent.ProviderMessageID), CostMinor: actual,
		}
		result.Attempts = append(result.Attempts, attempt)
		result.Status = DispatchSent
		result.Channel = channel
		if err := saveResult(&attempt); err != nil {
			return DispatchResult{}, err
		}
		return cloneDispatch(result), nil
	}
	// A fully failed dispatch is not stored, so a retry with the same
	// operation id can try again. Provider idempotency keys prevent duplicates.
	result.Status = DispatchFailed
	return cloneDispatch(result), nil
}

func validReconciledStatus(status AttemptStatus) bool {
	switch status {
	case AttemptAccepted, AttemptSent, AttemptDelivered, AttemptFailed:
		return true
	}
	return false
}

func attemptStatusRank(status AttemptStatus) int {
	switch status {
	case AttemptAccepted:
		return 1
	case AttemptSent:
		return 2
	case AttemptFailed:
		return 3
	case AttemptDelivered:
		return 4
	}
	return 0
}

// Reconcile asks the channel adapter for the latest state of one accepted
// message and updates the stored attempt and cost meter. A stale status that
// moves backwards is ignored so a delivered message stays delivered.
func (s *Service) Reconcile(ctx context.Context, tenantID, branchID, providerMessageID string) (Attempt, error) {
	if s == nil || s.store == nil {
		return Attempt{}, ErrNotReady
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	message := strings.TrimSpace(providerMessageID)
	if tenant == "" || branch == "" || message == "" {
		return Attempt{}, fmt.Errorf("%w: tenantId, branchId and providerMessageId are required", ErrInvalid)
	}
	lock := s.tenantLock(tenant)
	lock.Lock()
	defer lock.Unlock()

	stored, ok, err := s.store.GetAttempt(ctx, tenant, branch, message)
	if err != nil {
		return Attempt{}, err
	}
	if !ok || stored.BranchID != branch {
		return Attempt{}, ErrNotFound
	}
	provider, ok := s.providers[stored.Attempt.Channel]
	if !ok {
		return Attempt{}, fmt.Errorf("%w: %s", ErrNotReady, stored.Attempt.Channel)
	}
	reconciled, err := provider.Reconcile(ctx, message)
	if err != nil {
		// The adapter error is not repeated here: it can hold recipient data.
		return Attempt{}, fmt.Errorf("%w: %s", ErrProvider, stored.Attempt.Channel)
	}
	if reconciled.Status == "" {
		return Attempt{}, fmt.Errorf("%w: missing status", ErrBadProvider)
	}
	if !validReconciledStatus(reconciled.Status) {
		return Attempt{}, fmt.Errorf("%w: unknown status %q", ErrBadProvider, reconciled.Status)
	}
	if attemptStatusRank(reconciled.Status) < attemptStatusRank(stored.Attempt.Status) {
		return cloneAttempt(stored.Attempt), nil
	}
	cost := stored.Attempt.CostMinor
	if reconciled.ActualCostMinor != nil {
		if *reconciled.ActualCostMinor < 0 {
			return Attempt{}, fmt.Errorf("%w: negative cost", ErrBadProvider)
		}
		cost = *reconciled.ActualCostMinor
	} else if reconciled.Status == AttemptFailed {
		cost = 0
	}
	updated, err := s.store.UpdateAttempt(ctx, tenant, branch, message, reconciled.Status, cost)
	if err != nil {
		return Attempt{}, err
	}
	return updated.Attempt, nil
}

// Meter returns the monthly cap, spend and remaining balance for every channel.
func (s *Service) Meter(ctx context.Context, tenantID, month string) ([]Usage, error) {
	if s == nil || s.store == nil {
		return nil, ErrNotReady
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return nil, fmt.Errorf("%w: tenantId is required", ErrInvalid)
	}
	month = strings.TrimSpace(month)
	if month == "" {
		month = s.month()
	} else if _, err := time.Parse("2006-01", month); err != nil {
		return nil, fmt.Errorf("%w: month must be YYYY-MM", ErrInvalid)
	}
	out := make([]Usage, 0, len(Ladder))
	for _, channel := range Ladder {
		spent, err := s.store.Spent(ctx, tenant, month, channel)
		if err != nil {
			return nil, err
		}
		capMinor := s.caps[channel]
		remaining := capMinor - spent
		if remaining < 0 {
			remaining = 0
		}
		out = append(out, Usage{
			Channel: channel, Currency: s.currency, CapMinor: capMinor,
			SpentMinor: spent, RemainingMinor: remaining,
		})
	}
	return out, nil
}
