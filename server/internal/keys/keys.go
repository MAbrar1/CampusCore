// Package keys isolates credential key material behind a provider interface
// with active and retired key ids (IDC-01, IC-19 and IC-23).
//
// A retired key stays available through ByID until its expiry, so old tokens
// still open during the rotation window. Key material is never formatted or
// logged; use KeyInfo for metadata.
package keys

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"
)

// State is the lifecycle state of a key.
type State string

const (
	StateActive  State = "active"
	StateRetired State = "retired"
)

var (
	ErrNotFound      = errors.New("keys: key not found")
	ErrExpired       = errors.New("keys: key expired")
	ErrInvalid       = errors.New("keys: invalid key request")
	ErrNoActive      = errors.New("keys: no active key")
	ErrInvalidFile   = errors.New("keys: malformed key file")
	ErrNotConfigured = errors.New("keys: KMS provider is not configured")
)

// Key is one key record. Material is raw key bytes and is never included in
// String, GoString or KeyInfo.
type Key struct {
	ID        string
	State     State
	Material  []byte
	CreatedAt time.Time
	RetiredAt *time.Time
	ExpiresAt *time.Time
}

// String redacts key material so logs and error messages stay clean.
func (k Key) String() string {
	return fmt.Sprintf("keys.Key{ID:%s State:%s Material:REDACTED}", k.ID, k.State)
}

// GoString redacts key material under %#v formatting.
func (k Key) GoString() string { return k.String() }

// MarshalJSON encodes only safe metadata, never key material. This keeps a
// JSON slog handler or json.Marshal from leaking key bytes.
func (k Key) MarshalJSON() ([]byte, error) {
	return json.Marshal(infoFor(k))
}

// LogValue keeps key material out of every slog handler, including JSON.
func (k Key) LogValue() slog.Value {
	return slog.AnyValue(infoFor(k))
}

// KeyInfo is log-safe key metadata with no material.
type KeyInfo struct {
	ID        string     `json:"id"`
	State     State      `json:"state"`
	CreatedAt time.Time  `json:"createdAt"`
	RetiredAt *time.Time `json:"retiredAt,omitempty"`
	ExpiresAt *time.Time `json:"expiresAt,omitempty"`
}

// KeyProvider is the key custody interface. Rotate creates a new active key
// and retires the prior active key for the given lifetime.
type KeyProvider interface {
	Active(ctx context.Context) (Key, error)
	ByID(ctx context.Context, id string) (Key, error)
	Rotate(ctx context.Context, newKeyID string, lifetime time.Duration) (Key, error)
	List(ctx context.Context) ([]KeyInfo, error)
}

func cloneKey(key Key) Key {
	out := key
	out.Material = append([]byte(nil), key.Material...)
	if key.RetiredAt != nil {
		t := *key.RetiredAt
		out.RetiredAt = &t
	}
	if key.ExpiresAt != nil {
		t := *key.ExpiresAt
		out.ExpiresAt = &t
	}
	return out
}

func infoFor(key Key) KeyInfo {
	info := KeyInfo{ID: key.ID, State: key.State, CreatedAt: key.CreatedAt}
	if key.RetiredAt != nil {
		t := *key.RetiredAt
		info.RetiredAt = &t
	}
	if key.ExpiresAt != nil {
		t := *key.ExpiresAt
		info.ExpiresAt = &t
	}
	return info
}
