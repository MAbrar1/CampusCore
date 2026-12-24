package edge

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"campuscore/server/internal/sync"
)

func testSigner(t *testing.T) syncapi.ReceiptSigner {
	t.Helper()
	signer, err := syncapi.NewHMACSigner("edge-test", []byte("test-edge-key"))
	if err != nil {
		t.Fatalf("signer: %v", err)
	}
	return signer
}

func testStore(t *testing.T) (*Store, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "journal.jsonl")
	store, err := OpenStore(path)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })
	return store, path
}

func testService(t *testing.T, store *Store, forwarder Forwarder) *Service {
	t.Helper()
	svc, err := NewService(store, testSigner(t), forwarder, "edge-test-1", slog.Default())
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	return svc
}

func op(id, payload string) Operation {
	return Operation{
		OperationID:   id,
		BranchID:      "branch-1",
		ActorID:       "actor-1",
		EntityType:    "attendance_event",
		EntityID:      "entity-1",
		OperationType: "append",
		BaseRevision:  3,
		SchemaVersion: 1,
		PayloadHash:   PayloadDigest([]byte(payload)),
		Payload:       json.RawMessage(payload),
	}
}

// fakeCloud applies each operation once by id, like the real cloud inbox.
type fakeCloud struct {
	mu           sync.Mutex
	fail         error
	applications map[string]int
	deliveries   int
}

func (c *fakeCloud) Push(_ context.Context, _, _ string, ops []Operation) ([]CloudResult, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.fail != nil {
		return nil, c.fail
	}
	results := make([]CloudResult, 0, len(ops))
	for _, op := range ops {
		c.deliveries++
		// The real inbox dedupes by operation id, so a replay has one effect.
		if _, seen := c.applications[op.OperationID]; !seen {
			c.applications[op.OperationID] = 1
		}
		results = append(results, CloudResult{
			OperationID: op.OperationID,
			Disposition: "accepted",
			Receipt:     "cloud-receipt-" + op.OperationID,
		})
	}
	return results, nil
}

func TestLadder(t *testing.T) {
	cases := []struct {
		cloud, edge, peer bool
		want              Mode
	}{
		{true, true, true, ModeCloud},
		{false, true, true, ModeEdge},
		{false, false, true, ModePeer},
		{false, false, false, ModeLocal},
	}
	for _, tc := range cases {
		if got := Ladder(tc.cloud, tc.edge, tc.peer); got != tc.want {
			t.Fatalf("Ladder(%v,%v,%v) = %s, want %s", tc.cloud, tc.edge, tc.peer, got, tc.want)
		}
	}
}

func TestPushIsDurableAcrossRestartAndRetryIsStable(t *testing.T) {
	store, path := testStore(t)
	svc := testService(t, store, nil)

	results, err := svc.Push(context.Background(), "tenant-1", "device-1", []Operation{
		op("op-1", `{"status":"late"}`),
		op("op-2", `{"status":"absent"}`),
	})
	if err != nil {
		t.Fatalf("push: %v", err)
	}
	if len(results) != 2 || results[0].Disposition != storedDisposition {
		t.Fatalf("results = %+v", results)
	}
	claims, ok := svc.VerifyReceipt(results[0].Receipt)
	if !ok {
		t.Fatalf("edge receipt did not verify")
	}
	if claims["operationId"] != "op-1" || claims["disposition"] != storedDisposition {
		t.Fatalf("claims = %+v", claims)
	}
	if store.PendingCount() != 2 {
		t.Fatalf("pending = %d, want 2", store.PendingCount())
	}

	// Same ids again: no duplicate, same receipt.
	again, err := svc.Push(context.Background(), "tenant-1", "device-1", []Operation{
		op("op-1", `{"status":"late"}`),
	})
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if again[0].Receipt != results[0].Receipt {
		t.Fatalf("retry receipt changed")
	}

	// Kill and reopen: nothing lost.
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	reopened, err := OpenStore(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	if reopened.PendingCount() != 2 {
		t.Fatalf("after restart pending = %d, want 2", reopened.PendingCount())
	}
}

func TestRelayFailureKeepsOperationsThenAcks(t *testing.T) {
	store, path := testStore(t)
	cloud := &fakeCloud{applications: map[string]int{}, fail: errors.New("wan down")}
	svc := testService(t, store, cloud)

	if _, err := svc.Push(context.Background(), "tenant-1", "device-1", []Operation{
		op("op-1", `{"status":"late"}`),
		op("op-2", `{"status":"absent"}`),
	}); err != nil {
		t.Fatalf("push: %v", err)
	}

	forwarded, err := svc.Relay(context.Background())
	if err == nil {
		t.Fatalf("relay should fail while the WAN is down")
	}
	if forwarded != 0 || store.PendingCount() != 2 {
		t.Fatalf("forwarded=%d pending=%d, want 0 and 2", forwarded, store.PendingCount())
	}
	if svc.Status().Mode != ModeEdge {
		t.Fatalf("mode = %s, want edge", svc.Status().Mode)
	}

	cloud.mu.Lock()
	cloud.fail = nil
	cloud.mu.Unlock()

	forwarded, err = svc.Relay(context.Background())
	if err != nil {
		t.Fatalf("relay: %v", err)
	}
	if forwarded != 2 || store.PendingCount() != 0 {
		t.Fatalf("forwarded=%d pending=%d, want 2 and 0", forwarded, store.PendingCount())
	}
	if svc.Status().Mode != ModeCloud {
		t.Fatalf("mode = %s, want cloud", svc.Status().Mode)
	}

	// The ack is durable: a restart does not resend or lose it.
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	reopened, err := OpenStore(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	if reopened.PendingCount() != 0 {
		t.Fatalf("after restart pending = %d, want 0", reopened.PendingCount())
	}
}

func TestOperationAppliedOnceWhetherViaEdgeOrCloud(t *testing.T) {
	store, _ := testStore(t)
	cloud := &fakeCloud{applications: map[string]int{}}
	svc := testService(t, store, cloud)
	operation := op("op-once", `{"status":"late"}`)

	if _, err := svc.Push(context.Background(), "tenant-1", "device-1", []Operation{operation}); err != nil {
		t.Fatalf("push: %v", err)
	}
	if _, err := svc.Relay(context.Background()); err != nil {
		t.Fatalf("relay: %v", err)
	}
	// The same operation also arrives directly at the cloud, as a retry would.
	if _, err := cloud.Push(context.Background(), "tenant-1", "device-1", []Operation{operation}); err != nil {
		t.Fatalf("direct: %v", err)
	}
	if cloud.applications["op-once"] != 1 {
		t.Fatalf("cloud applied op-once %d times, want 1", cloud.applications["op-once"])
	}
	if cloud.deliveries != 2 {
		t.Fatalf("cloud deliveries = %d, want 2 (edge then direct)", cloud.deliveries)
	}

	// A second relay must not resend an acknowledged operation.
	forwarded, err := svc.Relay(context.Background())
	if err != nil {
		t.Fatalf("second relay: %v", err)
	}
	if forwarded != 0 {
		t.Fatalf("forwarded = %d, want 0", forwarded)
	}
	if cloud.deliveries != 2 {
		t.Fatalf("cloud deliveries changed: %d", cloud.deliveries)
	}
	if cloud.applications["op-once"] != 1 {
		t.Fatalf("cloud applied op-once %d times, want 1", cloud.applications["op-once"])
	}
}

func TestTornFinalJournalLineIsDiscarded(t *testing.T) {
	path := filepath.Join(t.TempDir(), "journal.jsonl")
	valid, _ := json.Marshal(journalLine{Kind: "op", Record: &Record{
		TenantID: "tenant-1", DeviceID: "device-1", Operation: op("op-1", `{"a":1}`),
	}})
	content := string(valid) + "\n" + `{"kind":"op","record":{"tenantId":"tenant-1"`
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	store, err := OpenStore(path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	defer store.Close()
	if store.PendingCount() != 1 {
		t.Fatalf("pending = %d, want 1", store.PendingCount())
	}
}

func TestHTTPRoutes(t *testing.T) {
	store, _ := testStore(t)
	svc := testService(t, store, nil)
	server, err := NewServer(svc)
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	server.Mount(mux)

	body := `{"tenantId":"tenant-1","deviceId":"device-1","operations":[` +
		`{"operationId":"op-1","branchId":"branch-1","actorId":"actor-1",` +
		`"entityType":"attendance_event","entityId":"entity-1","operationType":"append",` +
		`"baseRevision":3,"schemaVersion":1,"deviceSequence":1,` +
		`"payloadHash":"abc","payload":{"status":"late"}}]}`
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/edge/push", strings.NewReader(body)))
	if rec.Code != http.StatusOK {
		t.Fatalf("push status = %d: %s", rec.Code, rec.Body.String())
	}
	var pushed pushResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &pushed); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if len(pushed.Results) != 1 || pushed.Results[0].Receipt == "" {
		t.Fatalf("push response = %+v", pushed)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/edge/status", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	var status Status
	if err := json.Unmarshal(rec.Body.Bytes(), &status); err != nil {
		t.Fatalf("decode status: %v", err)
	}
	if status.Pending != 1 || status.Mode != ModeEdge {
		t.Fatalf("status = %+v", status)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/edge/relay", nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("relay status = %d, want 503", rec.Code)
	}
}

func TestPushWithoutSignerIsRefused(t *testing.T) {
	store, _ := testStore(t)
	svc, _ := NewService(store, nil, nil, "", nil)
	if _, err := svc.Push(context.Background(), "tenant-1", "device-1", []Operation{op("op-1", `{}`)}); err == nil {
		t.Fatalf("push should be refused without a signer")
	}
}
