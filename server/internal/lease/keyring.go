package lease

import (
	"crypto/ed25519"
	"errors"
	"strings"
	"sync"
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
	mu   sync.RWMutex
	keys map[string]keyEntry
}

func NewKeyring() *Keyring {
	return &Keyring{keys: make(map[string]keyEntry)}
}

// Add registers a public key. notAfter may be zero for an active key.
func (k *Keyring) Add(kid string, pub ed25519.PublicKey, status KeyStatus, notAfter time.Time) error {
	id := strings.TrimSpace(kid)
	if id == "" || len(pub) != ed25519.PublicKeySize {
		return errors.New("lease: keyring needs a kid and a valid ed25519 public key")
	}
	if status != KeyActive && status != KeyRetiring {
		return errors.New("lease: unknown key status")
	}

	k.mu.Lock()
	defer k.mu.Unlock()

	if _, dup := k.keys[id]; dup {
		return errors.New("lease: duplicate kid")
	}
	k.keys[id] = keyEntry{
		pub:      append(ed25519.PublicKey(nil), pub...),
		status:   status,
		notAfter: notAfter,
	}
	return nil
}

func (k *Keyring) lookup(kid string, now time.Time) (ed25519.PublicKey, error) {
	if k == nil {
		return nil, ErrUnknownKid
	}
	k.mu.RLock()
	e, ok := k.keys[kid]
	k.mu.RUnlock()

	if !ok {
		return nil, ErrUnknownKid
	}
	if !e.notAfter.IsZero() && !now.Before(e.notAfter) {
		return nil, ErrKeyExpired
	}
	return append(ed25519.PublicKey(nil), e.pub...), nil
}
