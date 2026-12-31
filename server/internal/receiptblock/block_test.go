package receiptblock

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/customisation_studio"
)

type memoryStore struct {
	devices map[string]Device
	blocks  []Block
	// overlapOnce makes the next Save lose the race, to prove the retry.
	overlapOnce bool
}

func newMemoryStore() *memoryStore {
	return &memoryStore{
		devices: map[string]Device{
			"device-1": {ID: "device-1", TenantID: "tenant-1", Status: "active"},
			"device-2": {ID: "device-2", TenantID: "tenant-1", Status: "revoked"},
		},
	}
}

func (m *memoryStore) FindDevice(_ context.Context, tenant, device string) (Device, error) {
	d, ok := m.devices[device]
	if !ok || d.TenantID != tenant {
		return Device{}, ErrDevice
	}
	return d, nil
}

func (m *memoryStore) NextFreeNumber(_ context.Context, _, _ string) (int64, error) {
	var next int64 = 1
	for _, b := range m.blocks {
		if b.Last >= next {
			next = b.Last + 1
		}
	}
	return next, nil
}

func (m *memoryStore) Save(_ context.Context, b Block) (Block, error) {
	if m.overlapOnce {
		m.overlapOnce = false
		return Block{}, ErrOverlap
	}
	for _, existing := range m.blocks {
		if b.First <= existing.Last && existing.First <= b.Last {
			return Block{}, ErrOverlap
		}
	}
	b.ID = "block-" + string(rune('a'+len(m.blocks)))
	if b.IssuedAt.IsZero() {
		b.IssuedAt = time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC)
	}
	m.blocks = append(m.blocks, b)
	return b, nil
}

func service(t *testing.T, store Store) *Service {
	t.Helper()
	signer, err := NewHMACSigner("test-key", []byte("a-test-signing-key"))
	if err != nil {
		t.Fatal(err)
	}
	return &Service{Store: store, Signer: signer, Now: func() time.Time {
		return time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC)
	}}
}

func TestIssueStartsAtOneAndContinues(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)

	first, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 500,
	})
	if err != nil {
		t.Fatal(err)
	}
	if first.First != 1 || first.Last != 500 {
		t.Fatalf("first block = %d..%d", first.First, first.Last)
	}
	if first.KeyID != "test-key" || len(first.Signature) != 32 {
		t.Fatalf("signature = %d bytes, key %q", len(first.Signature), first.KeyID)
	}

	second, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 500,
	})
	if err != nil {
		t.Fatal(err)
	}
	if second.First != 501 || second.Last != 1000 {
		t.Fatalf("second block = %d..%d", second.First, second.Last)
	}
}

func TestSignatureCoversTheRange(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	block, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 10,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !Verify(block, svc.Signer) {
		t.Fatal("the issued block does not verify")
	}
	tampered := block
	tampered.Last = block.Last + 1000
	if Verify(tampered, svc.Signer) {
		t.Fatal("a widened range still verified")
	}
	tampered = block
	tampered.DeviceID = "device-9"
	if Verify(tampered, svc.Signer) {
		t.Fatal("another device still verified")
	}
}

func TestRetriesALostRange(t *testing.T) {
	store := newMemoryStore()
	store.overlapOnce = true
	svc := service(t, store)

	block, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 10,
	})
	if err != nil {
		t.Fatal(err)
	}
	if block.First != 1 || block.Last != 10 {
		t.Fatalf("block = %d..%d", block.First, block.Last)
	}
}

func TestRefusals(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	ctx := context.Background()

	if _, err := svc.Issue(ctx, IssueInput{}); !errors.Is(err, ErrInput) {
		t.Fatalf("empty request: %v", err)
	}
	if _, err := svc.Issue(ctx, IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: MaxSize + 1,
	}); !errors.Is(err, ErrInput) {
		t.Fatalf("oversized block: %v", err)
	}
	if _, err := svc.Issue(ctx, IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-2",
	}); !errors.Is(err, ErrDevice) {
		t.Fatalf("revoked device: %v", err)
	}
	if _, err := svc.Issue(ctx, IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "unknown",
	}); !errors.Is(err, ErrDevice) {
		t.Fatalf("unknown device: %v", err)
	}
	if _, err := svc.Issue(ctx, IssueInput{
		TenantID: "tenant-2", BranchID: "branch-1", DeviceID: "device-1",
	}); !errors.Is(err, ErrDevice) {
		t.Fatalf("other tenant: %v", err)
	}

	unsigned := &Service{Store: store}
	if _, err := unsigned.Issue(ctx, IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1",
	}); !errors.Is(err, ErrSigner) {
		t.Fatalf("no signer: %v", err)
	}
	if _, err := (&Service{}).Issue(ctx, IssueInput{}); !errors.Is(err, ErrStore) {
		t.Fatalf("no store: %v", err)
	}
}

func TestPostIssuesAView(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)

	body := `{"tenantId":"tenant-1","branchId":"branch-1","deviceId":"device-1","count":250}`
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/receipt-blocks", strings.NewReader(body))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out blockView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.FirstNumber != 1 || out.LastNumber != 250 || out.KeyID != "test-key" {
		t.Fatalf("view = %+v", out)
	}
	sig, err := base64.StdEncoding.DecodeString(out.Signature)
	if err != nil || len(sig) != 32 {
		t.Fatalf("signature %q: %v", out.Signature, err)
	}
	issued := Block{
		TenantID: out.TenantID, BranchID: out.BranchID, DeviceID: out.DeviceID,
		First: out.FirstNumber, Last: out.LastNumber, KeyID: out.KeyID, Signature: sig,
	}
	if !Verify(issued, svc.Signer) {
		t.Fatal("the returned signature does not verify")
	}
}

func TestPostRefusesWithoutASigner(t *testing.T) {
	srv, err := NewServer(&Service{Store: newMemoryStore()}, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/receipt-blocks",
		strings.NewReader(`{"tenantId":"t","branchId":"b","deviceId":"d"}`))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d", rec.Code)
	}
}

func TestPostRefusesABadBody(t *testing.T) {
	srv, err := NewServer(service(t, newMemoryStore()), nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/receipt-blocks", strings.NewReader(`{"tenantId":`))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d", rec.Code)
	}
}

type fakeNumberingReader struct {
	rule customisationstudio.NumberingRule
}

func (f fakeNumberingReader) NumberingFormat(context.Context, string, string, string) (customisationstudio.NumberingRule, error) {
	return f.rule, nil
}

type fakeSetupReader struct {
	cfg customisationstudio.Config
}

func (f fakeSetupReader) Config(context.Context, string, string) (customisationstudio.Config, error) {
	return f.cfg, nil
}

func TestIssueCarriesSavedReceiptNumberPattern(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	svc.Numbering = fakeNumberingReader{rule: customisationstudio.NumberingRule{Pattern: "RCP-{year}-{seq}", NextNumber: 7}}
	block, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 5,
	})
	if err != nil {
		t.Fatal(err)
	}
	if block.NumberPattern != "RCP-{year}-{seq}" {
		t.Fatalf("pattern = %q", block.NumberPattern)
	}
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	if view := srv.view(block); view.NumberPattern != "RCP-{year}-{seq}" {
		t.Fatalf("view pattern = %q", view.NumberPattern)
	}
}

func TestIssueCarriesSavedReceiptHeader(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	svc.Setup = fakeSetupReader{cfg: customisationstudio.Config{
		Numbering: map[string]customisationstudio.NumberingRule{
			customisationstudio.NumberingReceipt: {Pattern: "REC/{seq}", NextNumber: 1},
		},
		ReceiptHeader: customisationstudio.ReceiptHeader{
			NameLatin: "Al Noor School", NameUrdu: "النور اسکول",
			Address: "Main Road", Footer: "Thank you",
		},
	}}
	block, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 5,
	})
	if err != nil {
		t.Fatal(err)
	}
	if block.NumberPattern != "REC/{seq}" || block.ReceiptHeader.NameLatin != "Al Noor School" {
		t.Fatalf("block = %+v", block)
	}
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	view := srv.view(block)
	if view.ReceiptHeader == nil || view.ReceiptHeader.NameUrdu != "النور اسکول" || view.ReceiptHeader.Footer != "Thank you" {
		t.Fatalf("view header = %+v", view.ReceiptHeader)
	}
}

func TestDeviceStatusAllowsOnlyActiveEnrolledDevices(t *testing.T) {
	store := newMemoryStore()
	svc := service(t, store)
	ctx := context.Background()

	status, err := svc.DeviceStatus(ctx, "tenant-1", "device-1")
	if err != nil || status != "active" {
		t.Fatalf("active device: status=%q err=%v", status, err)
	}
	if _, err := svc.DeviceStatus(ctx, "tenant-1", "device-2"); !errors.Is(err, ErrDevice) {
		t.Fatalf("revoked device: %v", err)
	}
	if _, err := svc.DeviceStatus(ctx, "tenant-1", "unknown"); !errors.Is(err, ErrDevice) {
		t.Fatalf("unknown device: %v", err)
	}
	if _, err := svc.DeviceStatus(ctx, "tenant-2", "device-1"); !errors.Is(err, ErrDevice) {
		t.Fatalf("other tenant: %v", err)
	}
	if _, err := svc.DeviceStatus(ctx, "", "device-1"); !errors.Is(err, ErrInput) {
		t.Fatalf("empty tenant: %v", err)
	}

	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	for _, tc := range []struct {
		query  string
		status int
		code   string
	}{
		{"?tenantId=tenant-1&deviceId=device-1", http.StatusOK, ""},
		{"?tenantId=tenant-1&deviceId=device-2", http.StatusForbidden, "device_not_active"},
		{"?tenantId=&deviceId=device-1", http.StatusBadRequest, "invalid_request"},
	} {
		req := httptest.NewRequest(http.MethodGet, "/v1/sync/device-status"+tc.query, nil)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		if rec.Code != tc.status {
			t.Fatalf("%s: status = %d, want %d", tc.query, rec.Code, tc.status)
		}
		if tc.code != "" {
			var problem map[string]any
			if err := json.Unmarshal(rec.Body.Bytes(), &problem); err != nil {
				t.Fatal(err)
			}
			if problem["code"] != tc.code || problem["title"] != tc.code {
				t.Fatalf("%s: problem = %v", tc.query, problem)
			}
		}
	}
}
