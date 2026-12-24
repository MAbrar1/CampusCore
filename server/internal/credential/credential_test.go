package credential

import (
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"strings"
	"testing"
	"time"
)

var now = time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC)

func ring(t testing.TB, kid string) *Keyring {
	t.Helper()
	k := NewKeyring()
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	_ = k.AddAEADKey(kid, key)
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	k.AddSigner(kid, priv)
	k.Active = kid
	return k
}

func issue(t testing.TB, k *Keyring) string {
	t.Helper()
	tok, err := Issue(k, "tenant-1", "gate", Claims{CredRef: "cred-ABC", SubjectKind: "student", StatusVersion: 1, Branch: "b1"},
		now.Add(-time.Hour), now.Add(24*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	return tok
}

func TestRoundTripAndNoPlaintext(t *testing.T) {
	k := ring(t, "k1")
	tok := issue(t, k)
	c, err := Open(tok, k, "tenant-1", "gate", now, nil)
	if err != nil || c.CredRef != "cred-ABC" {
		t.Fatalf("open: %v %+v", err, c)
	}
	if strings.Contains(tok, "cred-ABC") || strings.Contains(tok, "student") {
		t.Fatal("plaintext claim visible in token")
	}
}

func TestFailures(t *testing.T) {
	k := ring(t, "k1")
	tok := issue(t, k)
	parts := strings.Split(tok, ".")
	// Flip a leading signature character: the trailing base64 characters only carry
	// padding bits, so replacing them can leave the 64 decoded bytes unchanged.
	sig := []byte(parts[2])
	if sig[0] == 'A' {
		sig[0] = 'B'
	} else {
		sig[0] = 'A'
	}
	cases := []struct {
		name string
		tok  string
		now  time.Time
		ten  string
		aud  string
		want error
	}{
		{"wrong tenant", tok, now, "tenant-2", "gate", ErrWrongTenant},
		{"wrong audience", tok, now, "tenant-1", "canteen", ErrWrongAudience},
		{"expired", tok, now.Add(48 * time.Hour), "tenant-1", "gate", ErrExpired},
		{"not yet valid", tok, now.Add(-3 * time.Hour), "tenant-1", "gate", ErrNotYetValid},
		{"bad sig", parts[0] + "." + parts[1] + "." + string(sig), now, "tenant-1", "gate", ErrSignature},
		{"malformed", "CC8.x", now, "tenant-1", "gate", ErrMalformed},
		{"wrong prefix", "CC7." + parts[1] + "." + parts[2], now, "tenant-1", "gate", ErrMalformed},
		{"empty", "", now, "tenant-1", "gate", ErrMalformed},
	}
	for _, c := range cases {
		if _, err := Open(c.tok, k, c.ten, c.aud, c.now, nil); !errors.Is(err, c.want) {
			t.Errorf("%s: got %v want %v", c.name, err, c.want)
		}
	}
}

func TestTamperedCiphertextWithValidSignature(t *testing.T) {
	// Attacker with a stolen signer but a different AEAD key cannot forge claims.
	k := ring(t, "k1")
	forger := NewKeyring()
	_ = forger.AddAEADKey("k1", make([]byte, 32))
	forger.signer["k1"] = k.signer["k1"]
	forger.verify["k1"] = k.verify["k1"]
	forger.Active = "k1"
	tok := issue(t, forger)
	if _, err := Open(tok, k, "tenant-1", "gate", now, nil); !errors.Is(err, ErrTampered) {
		t.Fatalf("got %v", err)
	}
}

func TestRotationAndRetire(t *testing.T) {
	k := ring(t, "k1")
	old := issue(t, k)
	key2 := make([]byte, 32)
	_, _ = rand.Read(key2)
	_ = k.AddAEADKey("k2", key2)
	_, p2, _ := ed25519.GenerateKey(rand.Reader)
	k.AddSigner("k2", p2)
	k.Active = "k2"
	fresh := issue(t, k)
	for _, tok := range []string{old, fresh} {
		if _, err := Open(tok, k, "tenant-1", "gate", now, nil); err != nil {
			t.Fatalf("both keys should verify during rotation: %v", err)
		}
	}
	k.Retire("k1")
	if _, err := Open(old, k, "tenant-1", "gate", now, nil); !errors.Is(err, ErrUnknownKey) {
		t.Fatalf("retired key still accepted: %v", err)
	}
}

func TestRevocationAndFreshness(t *testing.T) {
	k := ring(t, "k1")
	tok := issue(t, k)
	rc := &RevocationCache{Revoked: map[string]bool{"cred-ABC": true}, FetchedAt: now.Add(-time.Minute), MaxAge: time.Hour}
	if _, err := Open(tok, k, "tenant-1", "gate", now, rc); !errors.Is(err, ErrRevoked) {
		t.Fatalf("got %v", err)
	}
	rc.FetchedAt = now.Add(-5 * time.Hour)
	if _, err := Open(tok, k, "tenant-1", "gate", now, rc); !errors.Is(err, ErrFreshnessUnknown) {
		t.Fatalf("got %v", err)
	}
}

func TestVerifierOnlyDevice(t *testing.T) {
	k := ring(t, "k1")
	tok := issue(t, k)
	dev := NewKeyring()
	dev.AddVerifier("k1", k.verify["k1"])
	dev.aead["k1"] = k.aead["k1"] // scoped decrypt key for gate audience
	if _, err := Open(tok, dev, "tenant-1", "gate", now, nil); err != nil {
		t.Fatal(err)
	}
}

func FuzzOpen(f *testing.F) {
	k := ring(f, "k1")
	f.Add(issue(f, k))
	f.Add("CC8..")
	f.Add("CC8.e30.AA")
	f.Fuzz(func(t *testing.T, s string) {
		_, _ = Open(s, k, "tenant-1", "gate", now, nil) // must never panic
	})
}
