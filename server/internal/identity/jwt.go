package identity

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math/big"
	"strings"
	"time"
)

const clockSkew = 30 * time.Second

type jwtHeader struct {
	Alg string `json:"alg"`
	Kid string `json:"kid"`
	Typ string `json:"typ"`
}

// verifyJWT verifies signature and claims, returning the claims map.
func verifyJWT(tok string, keys map[string]crypto.PublicKey, cfg Config) (map[string]any, error) {
	parts := strings.Split(tok, ".")
	if len(parts) != 3 || parts[0] == "" || parts[1] == "" || parts[2] == "" {
		return nil, ErrMalformedToken
	}

	headerBytes, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return nil, ErrMalformedToken
	}
	payloadBytes, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return nil, ErrMalformedToken
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return nil, ErrMalformedToken
	}

	var header jwtHeader
	if err := json.Unmarshal(headerBytes, &header); err != nil {
		return nil, ErrMalformedToken
	}
	if header.Kid == "" {
		return nil, ErrUnknownKey
	}

	key, ok := keys[header.Kid]
	if !ok || key == nil {
		return nil, ErrUnknownKey
	}

	signingInput := []byte(parts[0] + "." + parts[1])
	if err := verifySignature(header.Alg, key, signingInput, sig); err != nil {
		return nil, err
	}

	var claims map[string]any
	if err := json.Unmarshal(payloadBytes, &claims); err != nil {
		return nil, ErrMalformedToken
	}

	now := cfg.Now()
	if cfg.Issuer != "" {
		iss, _ := claims["iss"].(string)
		if iss != cfg.Issuer {
			return nil, ErrWrongIssuer
		}
	}
	if cfg.Audience != "" && !audienceOK(claims["aud"], cfg.Audience) {
		return nil, ErrWrongAudience
	}

	expUnix, ok := numericClaim(claims["exp"])
	if !ok {
		return nil, ErrMalformedToken
	}
	if now.After(time.Unix(expUnix, 0).Add(clockSkew)) {
		return nil, ErrExpired
	}

	if nbfRaw, hasNbf := claims["nbf"]; hasNbf && nbfRaw != nil {
		nbfUnix, ok := numericClaim(nbfRaw)
		if !ok {
			return nil, ErrMalformedToken
		}
		if now.Add(clockSkew).Before(time.Unix(nbfUnix, 0)) {
			return nil, ErrNotYetValid
		}
	}

	return claims, nil
}

func audienceOK(aud any, want string) bool {
	switch v := aud.(type) {
	case string:
		return v != "" && v == want
	case []any:
		for _, e := range v {
			if s, ok := e.(string); ok && s == want {
				return true
			}
		}
	case []string:
		for _, s := range v {
			if s == want {
				return true
			}
		}
	}
	return false
}

func numericClaim(v any) (int64, bool) {
	switch x := v.(type) {
	case float64:
		if x != float64(int64(x)) {
			return 0, false
		}
		return int64(x), true
	case json.Number:
		i, err := x.Int64()
		return i, err == nil
	}
	return 0, false
}

func verifySignature(alg string, key crypto.PublicKey, data, sig []byte) error {
	digest := sha256.Sum256(data)
	switch alg {
	case "RS256":
		k, ok := key.(*rsa.PublicKey)
		if !ok {
			return ErrInvalidSignature
		}
		if err := rsa.VerifyPKCS1v15(k, crypto.SHA256, digest[:], sig); err != nil {
			return ErrInvalidSignature
		}
		return nil

	case "ES256":
		k, ok := key.(*ecdsa.PublicKey)
		if !ok || k.Curve == nil {
			return ErrInvalidSignature
		}
		if len(sig) != 64 {
			return ErrInvalidSignature
		}
		r := new(big.Int).SetBytes(sig[:32])
		s := new(big.Int).SetBytes(sig[32:])
		n := k.Params().N
		if r.Sign() <= 0 || s.Sign() <= 0 || r.Cmp(n) >= 0 || s.Cmp(n) >= 0 {
			return ErrInvalidSignature
		}
		if !ecdsa.Verify(k, digest[:], r, s) {
			return ErrInvalidSignature
		}
		return nil

	default:
		return fmt.Errorf("identity: unsupported alg %s", alg)
	}
}
