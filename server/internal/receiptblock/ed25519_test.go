package receiptblock

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func edSigner(t *testing.T) *Ed25519Signer {
	t.Helper()
	seed := make([]byte, ed25519.SeedSize)
	for i := range seed {
		seed[i] = byte(i + 1)
	}
	signer, err := NewEd25519Signer("ed-1", ed25519.NewKeyFromSeed(seed))
	if err != nil {
		t.Fatal(err)
	}
	return signer
}

func edService(t *testing.T) *Service {
	t.Helper()
	return &Service{Store: newMemoryStore(), Signer: edSigner(t), Now: func() time.Time {
		return time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC)
	}}
}

func TestEd25519BlockVerifiesAndRefusesTampering(t *testing.T) {
	svc := edService(t)
	if Algorithm(svc.Signer) != AlgorithmEd25519 {
		t.Fatalf("algorithm = %q", Algorithm(svc.Signer))
	}
	block, err := svc.Issue(context.Background(), IssueInput{
		TenantID: "tenant-1", BranchID: "branch-1", DeviceID: "device-1", Size: 10,
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(block.Signature) != ed25519.SignatureSize {
		t.Fatalf("signature = %d bytes", len(block.Signature))
	}
	if !Verify(block, svc.Signer) {
		t.Fatal("the issued block does not verify")
	}

	// A device can verify with the published key alone, not the private one.
	pub := ed25519.PublicKey(PublicKeyOf(svc.Signer))
	if len(pub) != ed25519.PublicKeySize {
		t.Fatalf("public key = %d bytes", len(pub))
	}
	message := Payload(block.TenantID, block.BranchID, block.DeviceID, block.First, block.Last, block.KeyID)
	if !ed25519.Verify(pub, message, block.Signature) {
		t.Fatal("the public key does not verify the block")
	}

	for name, mutate := range map[string]func(*Block){
		"widened range":  func(b *Block) { b.Last += 1000 },
		"other device":   func(b *Block) { b.DeviceID = "device-9" },
		"other branch":   func(b *Block) { b.BranchID = "branch-9" },
		"other key id":   func(b *Block) { b.KeyID = "ed-2" },
		"other tenant":   func(b *Block) { b.TenantID = "tenant-9" },
		"changed number": func(b *Block) { b.First++ },
	} {
		tampered := block
		mutate(&tampered)
		if Verify(tampered, svc.Signer) {
			t.Fatalf("%s still verified", name)
		}
	}
}

func TestPublicKeyRoutePublishesTheVerifyKey(t *testing.T) {
	svc := edService(t)
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/sync/receipt-blocks/public-key", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("public key status %d: %s", rec.Code, rec.Body.String())
	}
	var key struct {
		KeyID     string `json:"keyId"`
		Algorithm string `json:"algorithm"`
		PublicKey string `json:"publicKey"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &key); err != nil {
		t.Fatal(err)
	}
	if key.KeyID != "ed-1" || key.Algorithm != AlgorithmEd25519 {
		t.Fatalf("key = %+v", key)
	}
	pub, err := base64.StdEncoding.DecodeString(key.PublicKey)
	if err != nil || len(pub) != ed25519.PublicKeySize {
		t.Fatalf("public key %q: %v", key.PublicKey, err)
	}

	// The block response carries the same key, so a device verifies at intake.
	body := `{"tenantId":"tenant-1","branchId":"branch-1","deviceId":"device-1","count":5}`
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/sync/receipt-blocks", strings.NewReader(body)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("issue status %d: %s", rec.Code, rec.Body.String())
	}
	var block blockView
	if err := json.Unmarshal(rec.Body.Bytes(), &block); err != nil {
		t.Fatal(err)
	}
	if block.Algorithm != AlgorithmEd25519 || block.PublicKey != key.PublicKey {
		t.Fatalf("block view = %+v", block)
	}
	sig, err := base64.StdEncoding.DecodeString(block.Signature)
	if err != nil {
		t.Fatal(err)
	}
	message := Payload(block.TenantID, block.BranchID, block.DeviceID,
		block.FirstNumber, block.LastNumber, block.KeyID)
	if !ed25519.Verify(ed25519.PublicKey(pub), message, sig) {
		t.Fatal("the response signature does not verify with the published key")
	}
}

func TestPublicKeyRouteRefusesASymmetricKey(t *testing.T) {
	signer, err := NewHMACSigner("hmac-1", []byte("a-test-signing-key"))
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(&Service{Store: newMemoryStore(), Signer: signer}, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/sync/receipt-blocks/public-key", nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), "a-test-signing-key") {
		t.Fatal("the response leaked the signing key")
	}
}

func TestNewEd25519SignerRefusesABadKey(t *testing.T) {
	if _, err := NewEd25519Signer("k", make([]byte, 5)); err == nil {
		t.Fatal("a short key was accepted")
	}
}
