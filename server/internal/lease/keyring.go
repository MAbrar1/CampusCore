package lease

import (
	"crypto/ed25519"
	"errors"
	"time"
)

// KeyStatus separates the key used for new leases from keys that only verify old ones.
type KeyStatus string

const (
	KeyActive   KeyStatus = "active"
	KeyRetiring KeyStatus = "retiring"
)

type keyEntry struct {
	pub      ed25519.PublicKey
	status   KeyStatus
	notAfter time.Time // zero means no end; leases are rejected from this instant on
}

// Keyring holds the public keys a device trusts, by Kid. It contains no private keys.
type Keyring struct {
	keys map[string]keyEntry
}

func NewKeyring() *Keyring { return &Keyring{keys: map[string]keyEntry{}} }

// Add registers a public key. notAfter may be zero for an active key.
func (k *Keyring) Add(kid string, pub ed25519.PublicKey, status KeyStatus, notAfter time.Time) error {
	if kid == "" || len(pub) != ed25519.PublicKeySize {
		return errors.New("lease: keyring needs a kid and a valid ed25519 public key")
	}
	if status != KeyActive && status != KeyRetiring {
		return errors.New("lease: unknown key status")
	}
	if _, dup := k.keys[kid]; dup {
		return errors.New("lease: duplicate kid")
	}
	k.keys[kid] = keyEntry{pub: pub, status: status, notAfter: notAfter}
	return nil
}

func (k *Keyring) lookup(kid string, now time.Time) (ed25519.PublicKey, error) {
	if k == nil {
		return nil, ErrUnknownKid
	}
	e, ok := k.keys[kid]
	if !ok {
		return nil, ErrUnknownKid
	}
	if !e.notAfter.IsZero() && !now.Before(e.notAfter) {
		return nil, ErrKeyExpired
	}
	return e.pub, nil
}
