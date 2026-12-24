// Package credential implements the CC8 opaque QR credential profile:
// AES-256-GCM sealed minimal claims plus an Ed25519 signature over the
// canonical envelope. The token carries no plaintext personal data.
//
// Token layout: "CC8." + base64url(envelope) + "." + base64url(signature)
// Envelope JSON: {v,kid,sk,tenant,aud,iat,nbf,exp,n,ct}. ct is claims
// ciphertext with tag; AAD binds version, kid, tenant, audience and expiry.
package credential

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"strings"
	"sync"
	"time"
)

const (
	Prefix       = "CC8"
	Version      = 8
	maxTokenSize = 1024
	skew         = 30 * time.Second
)

var (
	ErrMalformed        = errors.New("credential: malformed token")
	ErrUnknownKey       = errors.New("credential: unknown key id")
	ErrSignature        = errors.New("credential: signature invalid")
	ErrTampered         = errors.New("credential: authentication failed")
	ErrWrongTenant      = errors.New("credential: wrong tenant")
	ErrWrongAudience    = errors.New("credential: wrong audience")
	ErrExpired          = errors.New("credential: expired")
	ErrNotYetValid      = errors.New("credential: not yet valid")
	ErrRevoked          = errors.New("credential: revoked")
	ErrFreshnessUnknown = errors.New("credential: revocation freshness unknown")
	ErrVersion          = errors.New("credential: unsupported version")
)

var b64 = base64.RawURLEncoding

// Claims is the minimum sealed content; never add names, DOB, CNIC or phone.
// StudentID is the tenant-scoped student subject reference used by the gate.
type Claims struct {
	CredRef       string `json:"r"`
	SubjectKind   string `json:"k"`
	StudentID     string `json:"u,omitempty"`
	StaffID       string `json:"f,omitempty"`
	StatusVersion int    `json:"s"`
	Branch        string `json:"b"`
}

type envelope struct {
	V      int    `json:"v"`
	Kid    string `json:"kid"`
	Sk     string `json:"sk"`
	Tenant string `json:"tenant"`
	Aud    string `json:"aud"`
	Iat    int64  `json:"iat"`
	Nbf    int64  `json:"nbf"`
	Exp    int64  `json:"exp"`
	N      string `json:"n"`
	CT     string `json:"ct"`
}

// Keyring holds AEAD keys (active + retiring) and issuer signing/verification keys.
type Keyring struct {
	mu     sync.RWMutex
	aead   map[string][]byte
	signer map[string]ed25519.PrivateKey
	verify map[string]ed25519.PublicKey
	Active string // kid used for issuing
}

func NewKeyring() *Keyring {
	return &Keyring{
		aead:   make(map[string][]byte),
		signer: make(map[string]ed25519.PrivateKey),
		verify: make(map[string]ed25519.PublicKey),
	}
}

// AddAEADKey registers a 32-byte key under kid.
func (k *Keyring) AddAEADKey(kid string, key []byte) error {
	if kid == "" {
		return errors.New("credential: key id is required")
	}
	if len(key) != 32 {
		return errors.New("credential: AEAD key must be 32 bytes")
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	k.aead[kid] = append([]byte(nil), key...)
	return nil
}

// AddSigner registers an issuer private key (server side only).
func (k *Keyring) AddSigner(kid string, priv ed25519.PrivateKey) error {
	if kid == "" {
		return errors.New("credential: key id is required")
	}
	if len(priv) != ed25519.PrivateKeySize {
		return errors.New("credential: invalid Ed25519 private key")
	}
	pub, ok := priv.Public().(ed25519.PublicKey)
	if !ok || len(pub) != ed25519.PublicKeySize {
		return errors.New("credential: invalid Ed25519 public key")
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	k.signer[kid] = append(ed25519.PrivateKey(nil), priv...)
	k.verify[kid] = append(ed25519.PublicKey(nil), pub...)
	return nil
}

// AddVerifier registers a public key (verifier devices hold only these).
func (k *Keyring) AddVerifier(kid string, pub ed25519.PublicKey) error {
	if kid == "" {
		return errors.New("credential: key id is required")
	}
	if len(pub) != ed25519.PublicKeySize {
		return errors.New("credential: invalid Ed25519 public key")
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	k.verify[kid] = append(ed25519.PublicKey(nil), pub...)
	return nil
}

// Retire removes a key id so tokens under it stop issuing/verifying.
func (k *Keyring) Retire(kid string) {
	k.mu.Lock()
	defer k.mu.Unlock()
	delete(k.aead, kid)
	delete(k.signer, kid)
	delete(k.verify, kid)
}

func (k *Keyring) snapshotForIssue() (active string, aeadKey []byte, priv ed25519.PrivateKey, ok bool) {
	k.mu.RLock()
	defer k.mu.RUnlock()
	active = k.Active
	key, hasKey := k.aead[active]
	signerKey, hasSigner := k.signer[active]
	if active == "" || !hasKey || !hasSigner {
		return "", nil, nil, false
	}
	return active, append([]byte(nil), key...), append(ed25519.PrivateKey(nil), signerKey...), true
}

func (k *Keyring) lookupForOpen(kid, sk string) (aeadKey []byte, pub ed25519.PublicKey, ok bool) {
	k.mu.RLock()
	defer k.mu.RUnlock()
	key, hasKey := k.aead[kid]
	verifierKey, hasPub := k.verify[sk]
	if !hasKey || !hasPub {
		return nil, nil, false
	}
	return append([]byte(nil), key...), append(ed25519.PublicKey(nil), verifierKey...), true
}

func writeLenPrefixed(buf *bytes.Buffer, b []byte) {
	var l [4]byte
	binary.BigEndian.PutUint32(l[:], uint32(len(b)))
	_, _ = buf.Write(l[:])
	_, _ = buf.Write(b)
}

func aad(e envelope) []byte {
	var buf bytes.Buffer
	var v [4]byte
	binary.BigEndian.PutUint32(v[:], uint32(e.V))
	_, _ = buf.Write(v[:])
	writeLenPrefixed(&buf, []byte(e.Kid))
	writeLenPrefixed(&buf, []byte(e.Tenant))
	writeLenPrefixed(&buf, []byte(e.Aud))
	var exp [8]byte
	binary.BigEndian.PutUint64(exp[:], uint64(e.Exp))
	_, _ = buf.Write(exp[:])
	return buf.Bytes()
}

func decodeStrictJSON(data []byte, dst any) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return errors.New("credential: trailing JSON data")
	}
	return nil
}

// Issue seals claims for tenant and audience, valid between nbf and exp.
func Issue(k *Keyring, tenant, audience string, c Claims, nbf, exp time.Time) (string, error) {
	if k == nil {
		return "", ErrUnknownKey
	}
	active, key, priv, ok := k.snapshotForIssue()
	if !ok {
		return "", ErrUnknownKey
	}
	if !exp.After(nbf) || strings.TrimSpace(tenant) == "" || strings.TrimSpace(audience) == "" {
		return "", errors.New("credential: invalid validity or scope")
	}
	if strings.TrimSpace(c.CredRef) == "" || strings.TrimSpace(c.SubjectKind) == "" {
		return "", errors.New("credential: missing required claims")
	}

	blk, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(blk)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}

	nowUnix := time.Now().UTC().Unix()
	e := envelope{
		V:      Version,
		Kid:    active,
		Sk:     active,
		Tenant: tenant,
		Aud:    audience,
		Iat:    nowUnix,
		Nbf:    nbf.UTC().Unix(),
		Exp:    exp.UTC().Unix(),
		N:      b64.EncodeToString(nonce),
	}

	pt, err := json.Marshal(c)
	if err != nil {
		return "", err
	}
	e.CT = b64.EncodeToString(gcm.Seal(nil, nonce, pt, aad(e)))

	raw, err := json.Marshal(e)
	if err != nil {
		return "", err
	}
	body := b64.EncodeToString(raw)
	sig := ed25519.Sign(priv, []byte(Prefix+"."+body))
	tok := Prefix + "." + body + "." + b64.EncodeToString(sig)
	if len(tok) > maxTokenSize {
		return "", errors.New("credential: token too large")
	}
	return tok, nil
}

// RevocationCache is the bounded, signed status cache a verifier device holds.
type RevocationCache struct {
	Revoked   map[string]bool // credential refs
	FetchedAt time.Time
	MaxAge    time.Duration
}

// Open verifies and decrypts a token for the expected tenant and audience.
// The signature is checked first, then the AEAD tag, before claims are used.
func Open(tok string, k *Keyring, tenant, audience string, now time.Time, rc *RevocationCache) (Claims, error) {
	var zero Claims
	if k == nil || len(tok) == 0 || len(tok) > maxTokenSize {
		return zero, ErrMalformed
	}
	parts := strings.Split(tok, ".")
	if len(parts) != 3 || parts[0] != Prefix || parts[1] == "" || parts[2] == "" {
		return zero, ErrMalformed
	}
	sig, err := b64.DecodeString(parts[2])
	raw, err2 := b64.DecodeString(parts[1])
	if err != nil || err2 != nil || len(sig) != ed25519.SignatureSize {
		return zero, ErrMalformed
	}

	var e envelope
	if decodeStrictJSON(raw, &e) != nil {
		return zero, ErrMalformed
	}
	if e.V != Version {
		return zero, ErrVersion
	}
	if e.Kid == "" || e.Sk == "" || e.Tenant == "" || e.Aud == "" || e.N == "" || e.CT == "" {
		return zero, ErrMalformed
	}

	key, pub, ok := k.lookupForOpen(e.Kid, e.Sk)
	if !ok {
		return zero, ErrUnknownKey
	}
	if !ed25519.Verify(pub, []byte(parts[0]+"."+parts[1]), sig) {
		return zero, ErrSignature
	}
	if e.Tenant != tenant {
		return zero, ErrWrongTenant
	}
	if e.Aud != audience {
		return zero, ErrWrongAudience
	}
	if now.Add(skew).Before(time.Unix(e.Nbf, 0)) {
		return zero, ErrNotYetValid
	}
	if !now.Before(time.Unix(e.Exp, 0)) {
		return zero, ErrExpired
	}

	nonce, err := b64.DecodeString(e.N)
	ct, err2 := b64.DecodeString(e.CT)
	if err != nil || err2 != nil {
		return zero, ErrMalformed
	}

	blk, err := aes.NewCipher(key)
	if err != nil {
		return zero, ErrUnknownKey
	}
	gcm, err := cipher.NewGCM(blk)
	if err != nil {
		return zero, ErrMalformed
	}
	if len(nonce) != gcm.NonceSize() {
		return zero, ErrMalformed
	}

	pt, err := gcm.Open(nil, nonce, ct, aad(e))
	if err != nil {
		return zero, ErrTampered
	}

	var c Claims
	if decodeStrictJSON(pt, &c) != nil {
		return zero, ErrMalformed
	}
	if strings.TrimSpace(c.CredRef) == "" || strings.TrimSpace(c.SubjectKind) == "" {
		return zero, ErrMalformed
	}

	if rc != nil {
		if rc.MaxAge <= 0 || rc.FetchedAt.IsZero() || now.Before(rc.FetchedAt) || now.Sub(rc.FetchedAt) > rc.MaxAge {
			return c, ErrFreshnessUnknown
		}
		if rc.Revoked[c.CredRef] {
			return c, ErrRevoked
		}
	}
	return c, nil
}
