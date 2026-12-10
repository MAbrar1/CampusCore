// Package credential implements the CC8 opaque QR credential profile:
// AES-256-GCM sealed minimal claims plus an Ed25519 signature over the
// canonical envelope. The token carries no plaintext personal data.
//
// Token layout: "CC8." + base64url(envelope) + "." + base64url(signature)
// Envelope JSON: {v,kid,sk,tenant,aud,iat,nbf,exp,n,ct}. ct is claims
// ciphertext with tag; AAD binds version, kid, tenant, audience and expiry.
package credential

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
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
type Claims struct {
	CredRef       string `json:"r"`
	SubjectKind   string `json:"k"`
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
	aead   map[string][]byte
	signer map[string]ed25519.PrivateKey
	verify map[string]ed25519.PublicKey
	Active string // kid used for issuing
}

func NewKeyring() *Keyring {
	return &Keyring{aead: map[string][]byte{}, signer: map[string]ed25519.PrivateKey{}, verify: map[string]ed25519.PublicKey{}}
}

// AddAEADKey registers a 32-byte key under kid.
func (k *Keyring) AddAEADKey(kid string, key []byte) error {
	if len(key) != 32 {
		return errors.New("credential: AEAD key must be 32 bytes")
	}
	k.aead[kid] = append([]byte(nil), key...)
	return nil
}

// AddSigner registers an issuer private key (server side only).
func (k *Keyring) AddSigner(kid string, priv ed25519.PrivateKey) {
	k.signer[kid] = priv
	k.verify[kid] = priv.Public().(ed25519.PublicKey)
}

// AddVerifier registers a public key (verifier devices hold only these).
func (k *Keyring) AddVerifier(kid string, pub ed25519.PublicKey) { k.verify[kid] = pub }

// Retire removes a key id so tokens under it stop verifying.
func (k *Keyring) Retire(kid string) {
	delete(k.aead, kid)
	delete(k.signer, kid)
	delete(k.verify, kid)
}

func aad(e envelope) []byte {
	return []byte(fmt.Sprintf("%d|%s|%s|%s|%d", e.V, e.Kid, e.Tenant, e.Aud, e.Exp))
}

// Issue seals claims for tenant and audience, valid between nbf and exp.
func Issue(k *Keyring, tenant, audience string, c Claims, nbf, exp time.Time) (string, error) {
	key, ok := k.aead[k.Active]
	priv, ok2 := k.signer[k.Active]
	if !ok || !ok2 {
		return "", ErrUnknownKey
	}
	if !exp.After(nbf) || tenant == "" || audience == "" {
		return "", errors.New("credential: invalid validity or scope")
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
	e := envelope{V: Version, Kid: k.Active, Sk: k.Active, Tenant: tenant, Aud: audience,
		Iat: time.Now().Unix(), Nbf: nbf.Unix(), Exp: exp.Unix(), N: b64.EncodeToString(nonce)}
	pt, _ := json.Marshal(c)
	e.CT = b64.EncodeToString(gcm.Seal(nil, nonce, pt, aad(e)))
	raw, _ := json.Marshal(e)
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
	if len(tok) > maxTokenSize {
		return zero, ErrMalformed
	}
	parts := strings.Split(tok, ".")
	if len(parts) != 3 || parts[0] != Prefix {
		return zero, ErrMalformed
	}
	sig, err := b64.DecodeString(parts[2])
	raw, err2 := b64.DecodeString(parts[1])
	if err != nil || err2 != nil {
		return zero, ErrMalformed
	}
	var e envelope
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.DisallowUnknownFields()
	if dec.Decode(&e) != nil {
		return zero, ErrMalformed
	}
	if e.V != Version {
		return zero, ErrVersion
	}
	pub, ok := k.verify[e.Sk]
	key, ok2 := k.aead[e.Kid]
	if !ok || !ok2 {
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
	if err != nil || len(nonce) != gcm.NonceSize() {
		return zero, ErrMalformed
	}
	pt, err := gcm.Open(nil, nonce, ct, aad(e))
	if err != nil {
		return zero, ErrTampered
	}
	var c Claims
	if json.Unmarshal(pt, &c) != nil {
		return zero, ErrMalformed
	}
	if rc != nil {
		if now.Sub(rc.FetchedAt) > rc.MaxAge {
			return c, ErrFreshnessUnknown
		}
		if rc.Revoked[c.CredRef] {
			return c, ErrRevoked
		}
	}
	return c, nil
}
