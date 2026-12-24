package identity

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"

	"campuscore/server/internal/httpx"
	"testing"
	"time"
)

func signToken(t *testing.T, key *rsa.PrivateKey, claims map[string]any) string {
	t.Helper()
	header := map[string]any{"alg": "RS256", "typ": "JWT", "kid": "k1"}
	hb, _ := json.Marshal(header)
	pb, _ := json.Marshal(claims)
	enc := base64.RawURLEncoding
	signing := enc.EncodeToString(hb) + "." + enc.EncodeToString(pb)
	h := sha256.Sum256([]byte(signing))
	sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, h[:])
	if err != nil {
		t.Fatal(err)
	}
	return signing + "." + enc.EncodeToString(sig)
}

func clone(m map[string]any) map[string]any {
	out := make(map[string]any, len(m))
	for k, v := range m {
		out[k] = v
	}
	return out
}

func TestOIDC_TokenCases(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	psrc := &StaticKeySource{KeysMap: make(map[string]crypto.PublicKey)}
	psrc.KeysMap["k1"] = &key.PublicKey

	now := time.Now()
	auth := NewWithKeySource(Config{
		Issuer:   "https://iss.example",
		Audience: "campuscore",
		Now:      func() time.Time { return now },
	}, psrc)

	baseClaims := map[string]any{
		"iss":        "https://iss.example",
		"aud":        "campuscore",
		"sub":        "user-1",
		"exp":        float64(now.Add(time.Hour).Unix()),
		"iat":        float64(now.Unix()),
		"tenant_id":  "t-1",
		"branch_ids": []any{"b-1"},
		"admin":      false,
	}

	cases := []struct {
		name    string
		token   string
		wantErr bool
	}{
		{"missing header", "", true},
		{"valid", signToken(t, key, baseClaims), false},
		{"expired", signToken(t, key, func() map[string]any {
			c := clone(baseClaims)
			c["exp"] = float64(now.Add(-time.Hour).Unix())
			return c
		}()), true},
		{"wrong audience", signToken(t, key, func() map[string]any {
			c := clone(baseClaims)
			c["aud"] = "other"
			return c
		}()), true},
		{"wrong issuer", signToken(t, key, func() map[string]any {
			c := clone(baseClaims)
			c["iss"] = "https://evil.example"
			return c
		}()), true},
		{"bad signature", signToken(t, key, baseClaims) + "AAAA", true},
		{"missing tenant", signToken(t, key, func() map[string]any {
			c := clone(baseClaims)
			delete(c, "tenant_id")
			return c
		}()), true},
		{"not yet valid", signToken(t, key, func() map[string]any {
			c := clone(baseClaims)
			c["nbf"] = float64(now.Add(time.Hour).Unix())
			return c
		}()), true},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodGet, "/", nil)
			if tc.token != "" {
				req.Header.Set("Authorization", "Bearer "+tc.token)
			}
			p, err := auth.Authenticate(req)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("expected error, got principal %+v", p)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if p == nil || p.TenantID != "t-1" || p.Subject != "user-1" {
				t.Fatalf("bad principal: %+v", p)
			}
			if len(p.Branches) != 1 || p.Branches[0] != "b-1" {
				t.Fatalf("bad branches: %v", p.Branches)
			}
		})
	}
}

func TestScopeFromPrincipal(t *testing.T) {
	p := &httpx.Principal{TenantID: "t-1", Branches: []string{"b-1"}}
	scope, ok := ScopeFromPrincipal(p)
	if !ok || scope.TenantID != "t-1" || len(scope.Branches) != 1 {
		t.Fatalf("bad scope: %+v %v", scope, ok)
	}
	if _, ok := ScopeFromPrincipal(nil); ok {
		t.Fatal("nil principal should not yield scope")
	}
}
