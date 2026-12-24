package keys

import (
	"context"
	"time"
)

// KMSStub is the KMS adapter stub. It fails closed until a real KMS or HSM
// client is connected, so no code can mistake it for a key source.
type KMSStub struct {
	KeyID string
}

func (k *KMSStub) Active(context.Context) (Key, error) {
	return Key{}, ErrNotConfigured
}

func (k *KMSStub) ByID(context.Context, string) (Key, error) {
	return Key{}, ErrNotConfigured
}

func (k *KMSStub) Rotate(context.Context, string, time.Duration) (Key, error) {
	return Key{}, ErrNotConfigured
}

func (k *KMSStub) List(context.Context) ([]KeyInfo, error) {
	return nil, ErrNotConfigured
}

var _ KeyProvider = (*KMSStub)(nil)
