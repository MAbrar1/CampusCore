package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"testing"
)

func TestBuildGateKeyring(t *testing.T) {
	t.Setenv("CAMPUSCORE_CREDENTIAL_KEY_ID", "gate-k1")
	t.Setenv("CAMPUSCORE_CREDENTIAL_AEAD_KEY", "")
	t.Setenv("CAMPUSCORE_CREDENTIAL_SIGNING_KEY", "")
	ring, err := buildGateKeyring()
	if err != nil || ring != nil {
		t.Fatalf("empty keyring = %v err %v", ring, err)
	}

	aead := make([]byte, 32)
	if _, err := rand.Read(aead); err != nil {
		t.Fatal(err)
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("CAMPUSCORE_CREDENTIAL_AEAD_KEY", base64.StdEncoding.EncodeToString(aead))
	t.Setenv("CAMPUSCORE_CREDENTIAL_SIGNING_KEY", base64.StdEncoding.EncodeToString(priv))
	ring, err = buildGateKeyring()
	if err != nil {
		t.Fatalf("keyring: %v", err)
	}
	if ring == nil || ring.Active != "gate-k1" {
		t.Fatalf("keyring = %+v", ring)
	}

	t.Setenv("CAMPUSCORE_CREDENTIAL_SIGNING_KEY", "")
	if _, err := buildGateKeyring(); err == nil {
		t.Fatal("half-configured gate keys must fail")
	}
}
