package identity

import (
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"sync"
	"time"
)

const (
	maxJWKSBytes  int64 = 1 << 20 // 1 MiB
	jwksCacheTTL        = time.Hour
	minRSAModulus int   = 2048
)

type jwk struct {
	Kty string `json:"kty"`
	Kid string `json:"kid"`
	Alg string `json:"alg"`
	Use string `json:"use"`
	N   string `json:"n"`
	E   string `json:"e"`
	Crv string `json:"crv"`
	X   string `json:"x"`
	Y   string `json:"y"`
}

type jwksDoc struct {
	Keys []jwk `json:"keys"`
}

func cloneKeys(src map[string]crypto.PublicKey) map[string]crypto.PublicKey {
	if len(src) == 0 {
		return map[string]crypto.PublicKey{}
	}
	out := make(map[string]crypto.PublicKey, len(src))
	for kid, k := range src {
		out[kid] = k
	}
	return out
}

func fetchJWKS(ctx context.Context, cfg Config) (map[string]crypto.PublicKey, error) {
	if cfg.JWKSURL == "" {
		return nil, errors.New("identity: missing JWKS URL")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, cfg.JWKSURL, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")

	resp, err := cfg.HTTPClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("identity: jwks status %d", resp.StatusCode)
	}

	var doc jwksDoc
	limited := io.LimitReader(resp.Body, maxJWKSBytes)
	if err := json.NewDecoder(limited).Decode(&doc); err != nil {
		return nil, err
	}

	out := make(map[string]crypto.PublicKey, len(doc.Keys))
	for _, k := range doc.Keys {
		if k.Kid == "" {
			continue
		}
		if k.Use != "" && k.Use != "sig" {
			continue
		}
		pk, err := parseJWK(k)
		if err != nil {
			continue
		}
		out[k.Kid] = pk
	}
	if len(out) == 0 {
		return nil, errors.New("identity: no usable keys in jwks")
	}
	return out, nil
}

func parseJWK(k jwk) (crypto.PublicKey, error) {
	switch k.Kty {
	case "RSA":
		if k.N == "" || k.E == "" {
			return nil, errors.New("identity: missing RSA parameters")
		}
		nBytes, err := base64.RawURLEncoding.DecodeString(k.N)
		if err != nil {
			return nil, err
		}
		eBytes, err := base64.RawURLEncoding.DecodeString(k.E)
		if err != nil {
			return nil, err
		}
		n := new(big.Int).SetBytes(nBytes)
		if n.BitLen() < minRSAModulus {
			return nil, fmt.Errorf("identity: RSA modulus too small (%d bits)", n.BitLen())
		}
		e := 0
		for _, b := range eBytes {
			if e > (1<<31-1)>>8 {
				return nil, errors.New("identity: RSA exponent overflow")
			}
			e = e<<8 | int(b)
		}
		if e < 3 || e%2 == 0 {
			return nil, errors.New("identity: invalid RSA exponent")
		}
		return &rsa.PublicKey{N: n, E: e}, nil

	case "EC":
		if k.Crv != "P-256" {
			return nil, fmt.Errorf("identity: unsupported curve %s", k.Crv)
		}
		if k.X == "" || k.Y == "" {
			return nil, errors.New("identity: missing EC coordinates")
		}
		xBytes, err := base64.RawURLEncoding.DecodeString(k.X)
		if err != nil {
			return nil, err
		}
		yBytes, err := base64.RawURLEncoding.DecodeString(k.Y)
		if err != nil {
			return nil, err
		}
		x := new(big.Int).SetBytes(xBytes)
		y := new(big.Int).SetBytes(yBytes)
		curve := elliptic.P256()
		if !curve.IsOnCurve(x, y) {
			return nil, errors.New("identity: EC point not on P-256 curve")
		}
		return &ecdsa.PublicKey{
			Curve: curve,
			X:     x,
			Y:     y,
		}, nil
	}
	return nil, fmt.Errorf("identity: unsupported kty %s", k.Kty)
}

// httpKeySource caches JWKS keys and serializes refreshes to prevent stampedes.
type httpKeySource struct {
	cfg        Config
	mu         sync.Mutex
	keys       map[string]crypto.PublicKey
	fetchedAt  time.Time
	refreshing bool
	refreshCh  chan struct{}
}

func newHTTPKeySource(cfg Config) *httpKeySource {
	return &httpKeySource{cfg: cfg}
}

func (s *httpKeySource) Keys(ctx context.Context) (map[string]crypto.PublicKey, error) {
	s.mu.Lock()
	if len(s.keys) > 0 && time.Since(s.fetchedAt) < jwksCacheTTL {
		cached := cloneKeys(s.keys)
		s.mu.Unlock()
		return cached, nil
	}
	stale := cloneKeys(s.keys)
	s.mu.Unlock()

	ks, err := fetchJWKS(ctx, s.cfg)
	if err != nil {
		if len(stale) > 0 {
			return stale, nil // stale-while-error fallback
		}
		return nil, err
	}

	s.mu.Lock()
	s.keys = cloneKeys(ks)
	s.fetchedAt = time.Now()
	s.mu.Unlock()
	return cloneKeys(ks), nil
}

func (s *httpKeySource) Refresh(ctx context.Context) error {
	s.mu.Lock()
	if s.refreshing {
		ch := s.refreshCh
		s.mu.Unlock()
		select {
		case <-ch:
			return nil
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	s.refreshing = true
	ch := make(chan struct{})
	s.refreshCh = ch
	s.mu.Unlock()

	ks, err := fetchJWKS(ctx, s.cfg)

	s.mu.Lock()
	if err == nil {
		s.keys = cloneKeys(ks)
		s.fetchedAt = time.Now()
	}
	s.refreshing = false
	s.refreshCh = nil
	close(ch)
	s.mu.Unlock()

	return err
}

// StaticKeySource holds a fixed key set (tests).
type StaticKeySource struct {
	mu      sync.RWMutex
	KeysMap map[string]crypto.PublicKey
}

func (s *StaticKeySource) Keys(_ context.Context) (map[string]crypto.PublicKey, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return cloneKeys(s.KeysMap), nil
}

func (s *StaticKeySource) Refresh(_ context.Context) error { return nil }
