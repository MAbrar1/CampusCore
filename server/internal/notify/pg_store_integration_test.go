//go:build integration

package notify

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedNotifyBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyBranchContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Notice Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "ntc-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func notifyIntegrationNotice(tenant, branch, operation string) Notice {
	notice := testNotice(operation)
	notice.TenantID = tenant
	notice.BranchID = branch
	return notice
}

func TestPostgresNotifySurvivesRestart(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedNotifyBranch(t, owner, tenant)
	runtimeURL := testsupport.RuntimeURL(t, url)
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	ctx := context.Background()

	caps := map[Channel]int64{ChannelInApp: 0, ChannelPush: 100, ChannelWhatsApp: 1000, ChannelSMS: 1000}
	costs := map[Channel]int64{ChannelInApp: 0, ChannelPush: 50, ChannelWhatsApp: 70, ChannelSMS: 90}
	newProviders := func() (map[Channel]Provider, map[Channel]*fakeProvider) {
		fakes := map[Channel]*fakeProvider{}
		providers := map[Channel]Provider{}
		for _, channel := range Ladder {
			fake := &fakeProvider{channel: channel}
			fakes[channel] = fake
			providers[channel] = fake
		}
		fakes[ChannelInApp].sendErr = errors.New("no app session")
		return providers, fakes
	}
	openService := func() (*PostgresStore, *Service) {
		store, err := NewPostgres(runtimeURL)
		if err != nil {
			t.Fatalf("store: %v", err)
		}
		providers, _ := newProviders()
		svc, err := NewService(store, providers, Config{
			Currency: "PKR", MonthlyCaps: caps, UnitCosts: costs,
			Now: func() time.Time { return now },
		})
		if err != nil {
			_ = store.Close()
			t.Fatalf("service: %v", err)
		}
		return store, svc
	}

	// First process: two paid pushes fill the monthly cap.
	store, svc := openService()
	opOne, opTwo, opThree := testsupport.UUID(), testsupport.UUID(), testsupport.UUID()
	first, err := svc.Dispatch(ctx, notifyIntegrationNotice(tenant, branch, opOne))
	if err != nil {
		t.Fatalf("first dispatch: %v", err)
	}
	second, err := svc.Dispatch(ctx, notifyIntegrationNotice(tenant, branch, opTwo))
	if err != nil {
		t.Fatalf("second dispatch: %v", err)
	}
	if first.Status != DispatchSent || first.Channel != ChannelPush ||
		second.Status != DispatchSent || second.Channel != ChannelPush {
		t.Fatalf("dispatches = %+v / %+v", first, second)
	}
	messageID := first.Attempts[len(first.Attempts)-1].ProviderMessageID
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// Second process: a retry returns the stored result without sending again.
	store, svc = openService()
	providers, fakes := newProviders()
	restarted, err := NewService(store, providers, Config{
		Currency: "PKR", MonthlyCaps: caps, UnitCosts: costs,
		Now: func() time.Time { return now },
	})
	if err != nil {
		t.Fatalf("restarted service: %v", err)
	}
	retry, err := restarted.Dispatch(ctx, notifyIntegrationNotice(tenant, branch, opOne))
	if err != nil {
		t.Fatalf("retry after restart: %v", err)
	}
	if retry.Status != first.Status || retry.Channel != first.Channel ||
		len(retry.Attempts) != len(first.Attempts) {
		t.Fatalf("retry = %+v, want %+v", retry, first)
	}
	if len(fakes[ChannelPush].calls) != 0 {
		t.Fatalf("retry after restart sent again: calls=%d", len(fakes[ChannelPush].calls))
	}
	changed := notifyIntegrationNotice(tenant, branch, opOne)
	changed.Body = "A different body"
	if _, err := restarted.Dispatch(ctx, changed); !errors.Is(err, ErrConflict) {
		t.Fatalf("changed retry = %v, want ErrConflict", err)
	}

	// The cost meter is still full after the restart, so the next dispatch blocks.
	usage, err := restarted.Meter(ctx, tenant, "2026-12")
	if err != nil {
		t.Fatalf("meter after restart: %v", err)
	}
	for _, row := range usage {
		if row.Channel == ChannelPush && (row.SpentMinor != 100 || row.RemainingMinor != 0) {
			t.Fatalf("push usage after restart = %+v", row)
		}
	}
	blocked, err := restarted.Dispatch(ctx, notifyIntegrationNotice(tenant, branch, opThree))
	if err != nil {
		t.Fatalf("blocked dispatch: %v", err)
	}
	if blocked.Status != DispatchBlocked || blocked.Channel != ChannelPush {
		t.Fatalf("blocked = %+v", blocked)
	}
	if len(fakes[ChannelPush].calls) != 0 {
		t.Fatalf("blocked dispatch called push: calls=%d", len(fakes[ChannelPush].calls))
	}

	// Reconciliation updates the durable attempt and cost meter and survives reopen.
	fakes[ChannelPush].reconcileState = ProviderResult{
		Status: AttemptDelivered, ActualCostMinor: int64Ptr(65),
	}
	reconciled, err := restarted.Reconcile(ctx, tenant, branch, messageID)
	if err != nil {
		t.Fatalf("reconcile after restart: %v", err)
	}
	if reconciled.Status != AttemptDelivered || reconciled.CostMinor != 65 {
		t.Fatalf("reconciled = %+v", reconciled)
	}
	if _, err := restarted.Reconcile(ctx, tenant, testsupport.UUID(), messageID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("wrong branch reconcile = %v, want ErrNotFound", err)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("second close: %v", err)
	}

	store, svc = openService()
	defer store.Close()
	usage, err = svc.Meter(ctx, tenant, "2026-12")
	if err != nil {
		t.Fatalf("meter after second restart: %v", err)
	}
	for _, row := range usage {
		if row.Channel == ChannelPush && row.SpentMinor != 115 {
			t.Fatalf("push usage after reconciliation restart = %+v", row)
		}
	}
	stored, ok, err := store.GetAttempt(ctx, tenant, branch, messageID)
	if err != nil || !ok || stored.Status != AttemptDelivered || stored.CostMinor != 65 {
		t.Fatalf("stored attempt = %+v ok=%v err=%v", stored, ok, err)
	}
	storedBlocked, ok, err := store.FindDispatch(ctx, tenant, branch, opThree)
	if err != nil || !ok || storedBlocked.Result.Status != DispatchBlocked {
		t.Fatalf("stored blocked dispatch = %+v ok=%v err=%v", storedBlocked, ok, err)
	}
}
