package academics

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

const (
	// DefaultVerificationTTL is how long a printed report card QR stays valid.
	DefaultVerificationTTL = 365 * 24 * time.Hour
	tokenPrefix            = "rc1."
	maxVerificationToken   = 1024
)

var errBadToken = errors.New("academics: verification token is not valid")

func base64Key(raw string) ([]byte, error) {
	if strings.TrimSpace(raw) == "" {
		return nil, errBadToken
	}
	key, err := base64.RawURLEncoding.DecodeString(strings.TrimSpace(raw))
	if err != nil || len(key) != 32 {
		return nil, errBadToken
	}
	return key, nil
}

type verificationClaims struct {
	V        int    `json:"v"`
	ID       string `json:"id"`
	Tenant   string `json:"t"`
	Branch   string `json:"b"`
	IssuedAt int64  `json:"iat"`
	Expires  int64  `json:"exp"`
}

func ensureVerificationKey(state *State) ([]byte, error) {
	if state == nil {
		return nil, ErrStore
	}
	if state.VerificationKey != "" {
		if key, err := base64.RawURLEncoding.DecodeString(state.VerificationKey); err == nil && len(key) == 32 {
			return key, nil
		}
		return nil, fmt.Errorf("%w: stored verification key is invalid", ErrConflict)
	}
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		return nil, err
	}
	state.VerificationKey = base64.RawURLEncoding.EncodeToString(key)
	return key, nil
}

func signReportToken(key []byte, tenantID, branchID, cardID string, version int, issuedAt, expiresAt time.Time) (string, error) {
	if len(key) != 32 || cardID == "" {
		return "", errBadToken
	}
	payload, err := json.Marshal(verificationClaims{
		V: 1, ID: cardID, Tenant: tenantID, Branch: branchID,
		IssuedAt: issuedAt.Unix(), Expires: expiresAt.Unix(),
	})
	if err != nil {
		return "", err
	}
	body := tokenPrefix + base64.RawURLEncoding.EncodeToString(payload)
	mac := hmac.New(sha256.New, key)
	_, _ = mac.Write([]byte(body))
	return body + "." + base64.RawURLEncoding.EncodeToString(mac.Sum(nil)), nil
}

func verifyReportToken(key []byte, token string, now time.Time) (verificationClaims, error) {
	if len(key) != 32 || token == "" || len(token) > maxVerificationToken || !strings.HasPrefix(token, tokenPrefix) {
		return verificationClaims{}, errBadToken
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] != "rc1" {
		return verificationClaims{}, errBadToken
	}
	mac := hmac.New(sha256.New, key)
	_, _ = mac.Write([]byte(parts[0] + "." + parts[1]))
	expected := mac.Sum(nil)
	got, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || len(got) != len(expected) || !hmac.Equal(got, expected) {
		return verificationClaims{}, errBadToken
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return verificationClaims{}, errBadToken
	}
	var claims verificationClaims
	if err := json.Unmarshal(raw, &claims); err != nil || claims.V != 1 || claims.ID == "" ||
		claims.Tenant == "" || claims.Branch == "" || claims.Expires <= 0 {
		return verificationClaims{}, errBadToken
	}
	if now.Unix() >= claims.Expires {
		return verificationClaims{}, errBadToken
	}
	return claims, nil
}

type verifyWindow struct {
	start time.Time
	count int
}

func (s *Server) allowVerify(key string) bool {
	limit := s.VerifyLimit
	if limit <= 0 {
		limit = 20
	}
	window := s.VerifyWindow
	if window <= 0 {
		window = time.Minute
	}
	now := time.Now().UTC()
	if s.verifyNow != nil {
		now = s.verifyNow().UTC()
	}
	s.verifyMu.Lock()
	defer s.verifyMu.Unlock()
	if s.verifyHits == nil {
		s.verifyHits = make(map[string]verifyWindow)
	}
	if len(s.verifyHits) > 2048 {
		for k, v := range s.verifyHits {
			if now.Sub(v.start) >= window {
				delete(s.verifyHits, k)
			}
		}
	}
	entry := s.verifyHits[key]
	if entry.start.IsZero() || now.Sub(entry.start) >= window {
		entry = verifyWindow{start: now}
	}
	if entry.count >= limit {
		s.verifyHits[key] = entry
		return false
	}
	entry.count++
	s.verifyHits[key] = entry
	return true
}
