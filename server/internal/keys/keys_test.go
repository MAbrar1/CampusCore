package keys

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func sealWith(t *testing.T, material []byte, plain string) (nonce, ciphertext []byte) {
	t.Helper()
	block, err := aes.NewCipher(material)
	if err != nil {
		t.Fatal(err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatal(err)
	}
	nonce = make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		t.Fatal(err)
	}
	return nonce, gcm.Seal(nil, nonce, []byte(plain), nil)
}

func openWith(t *testing.T, material, nonce, ciphertext []byte) string {
	t.Helper()
	block, err := aes.NewCipher(material)
	if err != nil {
		t.Fatal(err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatal(err)
	}
	plain, err := gcm.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		t.Fatalf("old key cannot open token: %v", err)
	}
	return string(plain)
}

func TestFileProviderCreatesAndReloadsActiveKey(t *testing.T) {
	path := filepath.Join(t.TempDir(), "keys.json")
	fixed := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	provider, err := NewFileProvider(FileConfig{
		Path: path, InitialKeyID: "k1", Now: func() time.Time { return fixed },
	})
	if err != nil {
		t.Fatalf("new provider: %v", err)
	}
	active, err := provider.Active(context.Background())
	if err != nil {
		t.Fatalf("active: %v", err)
	}
	if active.ID != "k1" || active.State != StateActive || len(active.Material) != 32 {
		t.Fatalf("active key = %+v", active)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("key file mode = %o, want 600", info.Mode().Perm())
	}

	reopened, err := NewFileProvider(FileConfig{Path: path, Now: func() time.Time { return fixed }})
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	again, err := reopened.Active(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if again.ID != active.ID || !bytes.Equal(again.Material, active.Material) {
		t.Fatalf("active key changed after reopen")
	}
}

func TestRotationKeepsOldKeyOpenUntilExpiry(t *testing.T) {
	path := filepath.Join(t.TempDir(), "keys.json")
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	provider, err := NewFileProvider(FileConfig{
		Path: path, InitialKeyID: "k1", Retention: time.Hour,
		Now: func() time.Time { return now },
	})
	if err != nil {
		t.Fatal(err)
	}
	oldKey, err := provider.Active(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	nonce, ciphertext := sealWith(t, oldKey.Material, "student-ref-1")

	rotated, err := provider.Rotate(context.Background(), "k2", time.Hour)
	if err != nil {
		t.Fatalf("rotate: %v", err)
	}
	if rotated.ID != "k2" || rotated.State != StateActive {
		t.Fatalf("rotated key = %+v", rotated)
	}
	if bytes.Equal(rotated.Material, oldKey.Material) {
		t.Fatal("rotation reused the old material")
	}
	current, err := provider.Active(context.Background())
	if err != nil || current.ID != "k2" {
		t.Fatalf("active after rotate = %+v err %v", current, err)
	}
	retired, err := provider.ByID(context.Background(), "k1")
	if err != nil {
		t.Fatalf("retired key before expiry: %v", err)
	}
	if retired.State != StateRetired || retired.ExpiresAt == nil || !retired.ExpiresAt.Equal(now.Add(time.Hour)) {
		t.Fatalf("retired key = %+v", retired)
	}
	if got := openWith(t, retired.Material, nonce, ciphertext); got != "student-ref-1" {
		t.Fatalf("decrypted = %q", got)
	}

	// The retired key still works after a provider restart.
	reopened, err := NewFileProvider(FileConfig{Path: path, Now: func() time.Time { return now.Add(30 * time.Minute) }})
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	stillOpen, err := reopened.ByID(context.Background(), "k1")
	if err != nil || !bytes.Equal(stillOpen.Material, oldKey.Material) {
		t.Fatalf("retired key after restart = %+v err %v", stillOpen, err)
	}

	now = now.Add(2 * time.Hour)
	if _, err := provider.ByID(context.Background(), "k1"); !errors.Is(err, ErrExpired) {
		t.Fatalf("expired key = %v, want ErrExpired", err)
	}
	if _, err := provider.ByID(context.Background(), "missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing key = %v, want ErrNotFound", err)
	}
	if _, err := provider.ByID(context.Background(), "k2"); err != nil {
		t.Fatalf("active key lookup: %v", err)
	}
}

func TestKeyMaterialNeverAppearsInFormattingOrLogs(t *testing.T) {
	path := filepath.Join(t.TempDir(), "keys.json")
	provider, err := NewFileProvider(FileConfig{Path: path, InitialKeyID: "k1"})
	if err != nil {
		t.Fatal(err)
	}
	key, err := provider.Active(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	encoded := base64.StdEncoding.EncodeToString(key.Material)
	hexMaterial := ""
	for _, b := range key.Material {
		hexMaterial += strings.ToLower(string("0123456789abcdef"[b>>4]))
		hexMaterial += strings.ToLower(string("0123456789abcdef"[b&0x0f]))
	}

	var textBuf, jsonBuf bytes.Buffer
	textLogger := slog.New(slog.NewTextHandler(&textBuf, nil))
	jsonLogger := slog.New(slog.NewJSONHandler(&jsonBuf, nil))
	for _, logger := range []*slog.Logger{textLogger, jsonLogger} {
		logger.Info("key loaded", "key", key, "info", infoFor(key), "list", []KeyInfo{infoFor(key)})
	}
	logs := textBuf.String() + "\n" + jsonBuf.String()
	for _, secret := range []string{string(key.Material), encoded, hexMaterial} {
		if strings.Contains(logs, secret) {
			t.Fatalf("key material appeared in logs: %q", logs)
		}
	}
	if !strings.Contains(key.String(), "REDACTED") || strings.Contains(key.String(), encoded) {
		t.Fatalf("key string = %q", key.String())
	}
	if !strings.Contains(key.GoString(), "REDACTED") {
		t.Fatalf("key GoString = %q", key.GoString())
	}
	rawKey, err := json.Marshal(key)
	if err != nil {
		t.Fatal(err)
	}
	for _, raw := range [][]byte{rawKey} {
		for _, secret := range []string{string(key.Material), encoded, hexMaterial} {
			if strings.Contains(string(raw), secret) {
				t.Fatalf("JSON encoding leaked key material: %s", raw)
			}
		}
	}
	rawInfo, _ := json.Marshal(infoFor(key))
	if strings.Contains(string(rawInfo), encoded) {
		t.Fatalf("KeyInfo contains material: %s", rawInfo)
	}

	// A malformed key file error must not repeat its contents.
	badPath := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(badPath, []byte(`{"secret":"SUPERSECRET`), 0o600); err != nil {
		t.Fatal(err)
	}
	_, err = NewFileProvider(FileConfig{Path: badPath})
	if err == nil || strings.Contains(err.Error(), "SUPERSECRET") {
		t.Fatalf("malformed file error = %v", err)
	}
	if !errors.Is(err, ErrInvalidFile) {
		t.Fatalf("malformed file error = %v, want ErrInvalidFile", err)
	}
}

func TestRotationRestoresMemoryWhenSaveFails(t *testing.T) {
	path := filepath.Join(t.TempDir(), "keys.json")
	provider, err := NewFileProvider(FileConfig{Path: path, InitialKeyID: "k1"})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(path, 0o700); err != nil {
		t.Fatal(err)
	}
	if _, err := provider.Rotate(context.Background(), "k2", time.Hour); !errors.Is(err, ErrInvalidFile) {
		t.Fatalf("rotate with unwritable store = %v, want ErrInvalidFile", err)
	}
	active, err := provider.Active(context.Background())
	if err != nil || active.ID != "k1" || active.State != StateActive || active.RetiredAt != nil {
		t.Fatalf("active after failed save = %+v err %v", active, err)
	}
	if _, err := provider.ByID(context.Background(), "k2"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("new key after failed save = %v, want ErrNotFound", err)
	}
	old, err := provider.ByID(context.Background(), "k1")
	if err != nil || old.State != StateActive || old.ExpiresAt != nil {
		t.Fatalf("old key after failed save = %+v err %v", old, err)
	}
}

func TestKMSStubFailsClosed(t *testing.T) {
	stub := &KMSStub{KeyID: "kms-1"}
	if _, err := stub.Active(context.Background()); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("active = %v", err)
	}
	if _, err := stub.ByID(context.Background(), "kms-1"); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("by id = %v", err)
	}
	if _, err := stub.Rotate(context.Background(), "kms-2", time.Hour); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("rotate = %v", err)
	}
	if _, err := stub.List(context.Background()); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("list = %v", err)
	}
}
