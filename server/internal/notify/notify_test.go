package notify

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
	"unicode/utf8"
)

type fakeProvider struct {
	channel        Channel
	calls          []ProviderCall
	sendErr        error
	status         AttemptStatus
	messagePrefix  string
	cost           *int64
	sendDelay      time.Duration
	reconcileState ProviderResult
	reconcileErr   error
}

func (f *fakeProvider) Send(_ context.Context, call ProviderCall) (ProviderResult, error) {
	if f.sendDelay > 0 {
		time.Sleep(f.sendDelay)
	}
	f.calls = append(f.calls, call)
	if f.sendErr != nil {
		return ProviderResult{}, f.sendErr
	}
	status := f.status
	if status == "" {
		status = AttemptAccepted
	}
	prefix := f.messagePrefix
	if prefix == "" {
		prefix = string(f.channel)
	}
	return ProviderResult{
		ProviderMessageID: prefix + "-" + call.IdempotencyKey,
		Status:            status,
		ActualCostMinor:   f.cost,
	}, nil
}

func (f *fakeProvider) Reconcile(_ context.Context, providerMessageID string) (ProviderResult, error) {
	if f.reconcileErr != nil {
		return ProviderResult{}, f.reconcileErr
	}
	out := f.reconcileState
	if out.ProviderMessageID == "" {
		out.ProviderMessageID = providerMessageID
	}
	return out, nil
}

func int64Ptr(v int64) *int64 { return &v }

func testNotice(operation string) Notice {
	return Notice{
		TenantID: "tenant-1", BranchID: "branch-1", OperationID: operation,
		Recipient: Recipient{ID: "guardian-1", Phone: "+920000000001", DeviceToken: "device-1"},
		Category:  "attendance", Title: "Attendance notice",
		Body:      "Ayesha Khan was absent in Grade 5-A today.",
		ShortText: "  Ayesha Khan was absent in Grade 5-A today.  ",
	}
}

func newTestService(t *testing.T, providers map[Channel]Provider, caps, costs map[Channel]int64, now *time.Time) *Service {
	t.Helper()
	service, err := NewService(NewMemoryStore(), providers, Config{
		Currency: "PKR", MonthlyCaps: caps, UnitCosts: costs,
		Now: func() time.Time {
			if now == nil {
				return time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
			}
			return *now
		},
	})
	if err != nil {
		t.Fatalf("new service: %v", err)
	}
	return service
}

func callsOf(providers map[Channel]*fakeProvider, channel Channel) int {
	return len(providers[channel].calls)
}

func TestLadderFallsThroughAndPushHasNoStudentDetail(t *testing.T) {
	providers := map[Channel]Provider{}
	fakes := map[Channel]*fakeProvider{}
	for _, channel := range Ladder {
		fake := &fakeProvider{channel: channel}
		fakes[channel] = fake
		providers[channel] = fake
	}
	// The app is not reachable on the device, so the ladder moves to push.
	fakes[ChannelInApp].sendErr = errors.New("no app session")
	service := newTestService(t, providers,
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 1000, ChannelWhatsApp: 1000, ChannelSMS: 1000},
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 10, ChannelWhatsApp: 20, ChannelSMS: 30},
		nil)

	result, err := service.Dispatch(context.Background(), testNotice("op-1"))
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if result.Status != DispatchSent || result.Channel != ChannelPush {
		t.Fatalf("result = %+v, want sent on push", result)
	}
	if len(result.Attempts) != 2 || result.Attempts[0].Channel != ChannelInApp ||
		result.Attempts[0].Status != AttemptFailed || result.Attempts[1].Channel != ChannelPush ||
		result.Attempts[1].Status != AttemptAccepted {
		t.Fatalf("attempts = %+v", result.Attempts)
	}
	if callsOf(fakes, ChannelWhatsApp) != 0 || callsOf(fakes, ChannelSMS) != 0 {
		t.Fatalf("ladder did not stop at push: whatsapp=%d sms=%d",
			callsOf(fakes, ChannelWhatsApp), callsOf(fakes, ChannelSMS))
	}

	push := fakes[ChannelPush].calls[0]
	if push.Title != PushTitle || push.Text != PushText {
		t.Fatalf("push text = %q / %q", push.Title, push.Text)
	}
	for _, sensitive := range []string{"Ayesha", "Khan", "absent", "Grade 5-A", "Attendance notice"} {
		if strings.Contains(push.Title, sensitive) || strings.Contains(push.Text, sensitive) {
			t.Fatalf("push text contains student detail %q: %q / %q", sensitive, push.Title, push.Text)
		}
	}
	if utf8.RuneCountInString(push.Text) > MaxShortTextRunes {
		t.Fatalf("push text is not minimal: %d runes", utf8.RuneCountInString(push.Text))
	}
	if push.IdempotencyKey != "tenant-1:op-1:push" {
		t.Fatalf("idempotency key = %q", push.IdempotencyKey)
	}
}

func TestInAppRecordKeepsTheNotice(t *testing.T) {
	inApp := &fakeProvider{channel: ChannelInApp}
	service := newTestService(t, map[Channel]Provider{ChannelInApp: inApp},
		map[Channel]int64{ChannelPush: 1000},
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 10}, nil)

	result, err := service.Dispatch(context.Background(), testNotice("op-app"))
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if result.Status != DispatchSent || result.Channel != ChannelInApp {
		t.Fatalf("result = %+v", result)
	}
	if len(inApp.calls) != 1 || inApp.calls[0].Title != "Attendance notice" ||
		inApp.calls[0].Text != "Ayesha Khan was absent in Grade 5-A today." {
		t.Fatalf("in-app call = %+v", inApp.calls)
	}
}

func TestCostCapStopsSendingAndMeterResetsByMonth(t *testing.T) {
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	providers := map[Channel]Provider{}
	fakes := map[Channel]*fakeProvider{}
	for _, channel := range Ladder {
		fake := &fakeProvider{channel: channel}
		fakes[channel] = fake
		providers[channel] = fake
	}
	fakes[ChannelInApp].sendErr = errors.New("no app session")
	service := newTestService(t, providers,
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 100, ChannelWhatsApp: 1000, ChannelSMS: 1000},
		map[Channel]int64{ChannelInApp: 0, ChannelPush: 50, ChannelWhatsApp: 70, ChannelSMS: 90},
		&now)

	for _, operation := range []string{"cap-1", "cap-2"} {
		result, err := service.Dispatch(context.Background(), testNotice(operation))
		if err != nil {
			t.Fatalf("dispatch %s: %v", operation, err)
		}
		if result.Status != DispatchSent || result.Channel != ChannelPush {
			t.Fatalf("dispatch %s = %+v", operation, result)
		}
	}
	blocked, err := service.Dispatch(context.Background(), testNotice("cap-3"))
	if err != nil {
		t.Fatalf("blocked dispatch: %v", err)
	}
	if blocked.Status != DispatchBlocked || blocked.Channel != ChannelPush {
		t.Fatalf("blocked = %+v", blocked)
	}
	if callsOf(fakes, ChannelPush) != 2 {
		t.Fatalf("push calls = %d, want 2", callsOf(fakes, ChannelPush))
	}
	if callsOf(fakes, ChannelWhatsApp) != 0 || callsOf(fakes, ChannelSMS) != 0 {
		t.Fatalf("cap did not stop the ladder: whatsapp=%d sms=%d",
			callsOf(fakes, ChannelWhatsApp), callsOf(fakes, ChannelSMS))
	}
	if len(blocked.Attempts) == 0 || blocked.Attempts[len(blocked.Attempts)-1].Status != AttemptBlocked {
		t.Fatalf("blocked attempts = %+v", blocked.Attempts)
	}

	usage, err := service.Meter(context.Background(), "tenant-1", "2026-12")
	if err != nil {
		t.Fatalf("meter: %v", err)
	}
	var push Usage
	for _, row := range usage {
		if row.Channel == ChannelPush {
			push = row
		}
	}
	if push.CapMinor != 100 || push.SpentMinor != 100 || push.RemainingMinor != 0 || push.Currency != "PKR" {
		t.Fatalf("push usage = %+v", push)
	}

	now = time.Date(2027, 1, 2, 9, 0, 0, 0, time.UTC)
	nextMonth, err := service.Dispatch(context.Background(), testNotice("cap-4"))
	if err != nil {
		t.Fatalf("next month: %v", err)
	}
	if nextMonth.Status != DispatchSent || nextMonth.Channel != ChannelPush {
		t.Fatalf("next month dispatch = %+v", nextMonth)
	}
	if callsOf(fakes, ChannelPush) != 3 {
		t.Fatalf("push calls after month reset = %d, want 3", callsOf(fakes, ChannelPush))
	}
}

func TestRetryReturnsSameResultAndChangedPayloadConflicts(t *testing.T) {
	inApp := &fakeProvider{channel: ChannelInApp}
	service := newTestService(t, map[Channel]Provider{ChannelInApp: inApp},
		map[Channel]int64{ChannelPush: 1000}, map[Channel]int64{ChannelPush: 10}, nil)

	notice := testNotice("same-op")
	first, err := service.Dispatch(context.Background(), notice)
	if err != nil {
		t.Fatalf("first: %v", err)
	}
	second, err := service.Dispatch(context.Background(), notice)
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if first.Status != second.Status || first.Channel != second.Channel ||
		len(second.Attempts) != len(first.Attempts) || len(inApp.calls) != 1 {
		t.Fatalf("retry sent again or changed result: first=%+v second=%+v calls=%d", first, second, len(inApp.calls))
	}
	changed := notice
	changed.Body = "A different body"
	if _, err := service.Dispatch(context.Background(), changed); !errors.Is(err, ErrConflict) {
		t.Fatalf("changed payload = %v, want ErrConflict", err)
	}
	if len(inApp.calls) != 1 {
		t.Fatalf("conflicting retry sent again: calls=%d", len(inApp.calls))
	}
}

func TestReconcileUpdatesStatusAndActualCost(t *testing.T) {
	push := &fakeProvider{channel: ChannelPush}
	service := newTestService(t, map[Channel]Provider{ChannelPush: push},
		map[Channel]int64{ChannelPush: 200}, map[Channel]int64{ChannelPush: 50}, nil)

	notice := testNotice("rec-1")
	notice.Recipient.DeviceToken = ""
	result, err := service.Dispatch(context.Background(), notice)
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if result.Status != DispatchSent || result.Channel != ChannelPush {
		t.Fatalf("result = %+v", result)
	}
	messageID := result.Attempts[len(result.Attempts)-1].ProviderMessageID

	push.reconcileState = ProviderResult{Status: AttemptDelivered, ActualCostMinor: int64Ptr(65)}
	updated, err := service.Reconcile(context.Background(), "tenant-1", "branch-1", messageID)
	if err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	if updated.Status != AttemptDelivered || updated.CostMinor != 65 {
		t.Fatalf("updated = %+v", updated)
	}
	usage, err := service.Meter(context.Background(), "tenant-1", "")
	if err != nil {
		t.Fatalf("meter: %v", err)
	}
	for _, row := range usage {
		if row.Channel == ChannelPush && (row.SpentMinor != 65 || row.RemainingMinor != 135) {
			t.Fatalf("usage after delivered = %+v", row)
		}
	}

	secondNotice := testNotice("rec-2")
	result, err = service.Dispatch(context.Background(), secondNotice)
	if err != nil {
		t.Fatalf("second dispatch: %v", err)
	}
	secondID := result.Attempts[len(result.Attempts)-1].ProviderMessageID
	push.reconcileState = ProviderResult{Status: AttemptFailed}
	if _, err := service.Reconcile(context.Background(), "tenant-1", "branch-1", secondID); err != nil {
		t.Fatalf("reconcile failed: %v", err)
	}
	usage, err = service.Meter(context.Background(), "tenant-1", "")
	if err != nil {
		t.Fatalf("meter: %v", err)
	}
	for _, row := range usage {
		if row.Channel == ChannelPush && row.SpentMinor != 65 {
			t.Fatalf("usage after failed reconciliation = %+v", row)
		}
	}
	if _, err := service.Reconcile(context.Background(), "tenant-1", "branch-1", "missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing reconcile = %v, want ErrNotFound", err)
	}
	if _, err := service.Reconcile(context.Background(), "tenant-1", "other-branch", messageID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("wrong branch reconcile = %v, want ErrNotFound", err)
	}

	// A stale status that moves backwards is ignored and keeps the actual cost.
	push.reconcileState = ProviderResult{Status: AttemptAccepted, ActualCostMinor: int64Ptr(10)}
	stale, err := service.Reconcile(context.Background(), "tenant-1", "branch-1", messageID)
	if err != nil {
		t.Fatalf("stale reconcile: %v", err)
	}
	if stale.Status != AttemptDelivered || stale.CostMinor != 65 {
		t.Fatalf("stale reconcile changed attempt: %+v", stale)
	}
}

func TestMinimalTextAndFallbackToSMS(t *testing.T) {
	sms := &fakeProvider{channel: ChannelSMS}
	service := newTestService(t, map[Channel]Provider{ChannelSMS: sms},
		map[Channel]int64{ChannelSMS: 1000}, map[Channel]int64{ChannelSMS: 90}, nil)

	notice := testNotice("sms-1")
	notice.ShortText = "  " + strings.Repeat("Minimal notice. ", 20) + "\nSecond line  "
	result, err := service.Dispatch(context.Background(), notice)
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if result.Status != DispatchSent || result.Channel != ChannelSMS {
		t.Fatalf("result = %+v", result)
	}
	if len(sms.calls) != 1 {
		t.Fatalf("sms calls = %d", len(sms.calls))
	}
	text := sms.calls[0].Text
	if utf8.RuneCountInString(text) > MaxShortTextRunes {
		t.Fatalf("sms text has %d runes, want <= %d", utf8.RuneCountInString(text), MaxShortTextRunes)
	}
	if strings.ContainsAny(text, "\n\r") || strings.Contains(text, "  ") {
		t.Fatalf("sms text is not minimal single-line: %q", text)
	}
	if sms.calls[0].Title != "" {
		t.Fatalf("sms title = %q, want empty", sms.calls[0].Title)
	}
}

func TestCostCapIsAtomicAcrossConcurrentSends(t *testing.T) {
	push := &fakeProvider{channel: ChannelPush, sendDelay: 20 * time.Millisecond}
	service := newTestService(t, map[Channel]Provider{ChannelPush: push},
		map[Channel]int64{ChannelPush: 50}, map[Channel]int64{ChannelPush: 50}, nil)

	results := make(chan DispatchResult, 2)
	errs := make(chan error, 2)
	for _, operation := range []string{"race-1", "race-2"} {
		go func(operation string) {
			result, err := service.Dispatch(context.Background(), testNotice(operation))
			results <- result
			errs <- err
		}(operation)
	}
	sent, blocked := 0, 0
	for i := 0; i < 2; i++ {
		if err := <-errs; err != nil {
			t.Fatalf("concurrent dispatch: %v", err)
		}
		switch result := <-results; result.Status {
		case DispatchSent:
			sent++
		case DispatchBlocked:
			blocked++
		default:
			t.Fatalf("unexpected result: %+v", result)
		}
	}
	if sent != 1 || blocked != 1 || len(push.calls) != 1 {
		t.Fatalf("cap race: sent=%d blocked=%d calls=%d, want 1/1/1", sent, blocked, len(push.calls))
	}
}

func TestRejectsInvalidConfigurationAndNotice(t *testing.T) {
	if _, err := NewService(nil, nil, Config{}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("nil store = %v, want ErrInvalid", err)
	}
	if _, err := NewService(NewMemoryStore(), nil, Config{
		MonthlyCaps: map[Channel]int64{ChannelSMS: -1},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative cap = %v, want ErrInvalid", err)
	}
	service := newTestService(t, nil, nil, nil, nil)
	if _, err := service.Dispatch(context.Background(), Notice{}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty notice = %v, want ErrInvalid", err)
	}
}
