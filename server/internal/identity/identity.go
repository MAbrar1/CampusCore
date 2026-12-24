// Package identity turns a bearer token into a verified principal carrying
// tenant and branch scope, and provides the tenant-context hook used to set
// row-level security on a database session.
package identity

import (
	"context"
	"crypto"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

// Sentinel errors. Handlers must not echo their detail to clients; httpx.Chain
// already returns a generic 401.
var (
	ErrMissingToken     = errors.New("identity: missing bearer token")
	ErrMalformedToken   = errors.New("identity: malformed token")
	ErrInvalidSignature = errors.New("identity: invalid signature")
	ErrUnknownKey       = errors.New("identity: unknown signing key")
	ErrExpired          = errors.New("identity: token expired")
	ErrNotYetValid      = errors.New("identity: token not yet valid")
	ErrWrongIssuer      = errors.New("identity: wrong issuer")
	ErrWrongAudience    = errors.New("identity: wrong audience")
	ErrMissingTenant    = errors.New("identity: missing tenant claim")
)

// Config configures an OIDC authenticator.
type Config struct {
	Issuer           string
	Audience         string
	JWKSURL          string // optional override; derived from Issuer when empty
	TenantClaim      string // default "tenant_id"
	BranchClaim      string // default "branch_ids"
	AdminClaim       string // default "admin"
	RolesClaim       string // default "roles"
	PermissionsClaim string // default "permissions"
	HTTPClient       *http.Client
	Now              func() time.Time
}

func (c *Config) defaults() {
	if c.TenantClaim == "" {
		c.TenantClaim = "tenant_id"
	}
	if c.BranchClaim == "" {
		c.BranchClaim = "branch_ids"
	}
	if c.AdminClaim == "" {
		c.AdminClaim = "admin"
	}
	if c.RolesClaim == "" {
		c.RolesClaim = "roles"
	}
	if c.PermissionsClaim == "" {
		c.PermissionsClaim = "permissions"
	}
	if c.HTTPClient == nil {
		c.HTTPClient = &http.Client{Timeout: 5 * time.Second}
	}
	if c.Now == nil {
		c.Now = time.Now
	}
	if c.JWKSURL == "" && c.Issuer != "" {
		c.JWKSURL = strings.TrimRight(c.Issuer, "/") + "/.well-known/jwks.json"
	}
}

// KeySource supplies signing keys by kid. Implementations must be safe for
// concurrent use. Refresh forces a re-fetch (key rotation).
type KeySource interface {
	Keys(ctx context.Context) (map[string]crypto.PublicKey, error)
	Refresh(ctx context.Context) error
}

// OIDCAuthenticator implements httpx.Authenticator.
type OIDCAuthenticator struct {
	cfg    Config
	source KeySource
}

// NewOIDC builds an authenticator backed by an HTTP JWKS endpoint.
func NewOIDC(cfg Config) *OIDCAuthenticator {
	cfg.defaults()
	return &OIDCAuthenticator{cfg: cfg, source: newHTTPKeySource(cfg)}
}

// NewWithKeySource builds an authenticator with an injected key source, used
// for tests and for in-process key rotation.
func NewWithKeySource(cfg Config, src KeySource) *OIDCAuthenticator {
	cfg.defaults()
	return &OIDCAuthenticator{cfg: cfg, source: src}
}

func peekKid(tok string) string {
	parts := strings.Split(tok, ".")
	if len(parts) != 3 || parts[0] == "" {
		return ""
	}
	hb, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return ""
	}
	var h struct {
		Kid string `json:"kid"`
	}
	if json.Unmarshal(hb, &h) != nil {
		return ""
	}
	return h.Kid
}

// Authenticate implements httpx.Authenticator.
func (a *OIDCAuthenticator) Authenticate(r *http.Request) (*httpx.Principal, error) {
	if a.source == nil {
		return nil, ErrUnknownKey
	}
	tok, err := bearerToken(r)
	if err != nil {
		return nil, err
	}

	kid := peekKid(tok)
	keys, err := a.source.Keys(r.Context())
	if err != nil {
		return nil, err
	}

	claims, err := verifyJWT(tok, keys, a.cfg)
	if errors.Is(err, ErrUnknownKey) && kid != "" {
		if rerr := a.source.Refresh(r.Context()); rerr == nil {
			if refreshedKeys, kerr := a.source.Keys(r.Context()); kerr == nil {
				claims, err = verifyJWT(tok, refreshedKeys, a.cfg)
			}
		}
	}
	if err != nil {
		return nil, err
	}

	roles := toStringSlice(claims[a.cfg.RolesClaim])
	platform := isPlatformRoleSet(roles)

	tenant, _ := claims[a.cfg.TenantClaim].(string)
	tenant = strings.TrimSpace(tenant)
	// A platform operator is not inside a school, so the tenant claim is optional only
	// when the token carries a verified platform role.
	if tenant == "" && !platform {
		return nil, ErrMissingTenant
	}

	branches := toStringSlice(claims[a.cfg.BranchClaim])
	admin, _ := claims[a.cfg.AdminClaim].(bool)
	permissions := toStringSlice(claims[a.cfg.PermissionsClaim])
	if len(permissions) == 0 {
		// A tenant token may rely on its roles: the canonical role table expands here, at
		// verification time, so the identity provider does not have to enumerate
		// permissions and cannot grant one the role table does not hold.
		permissions = TenantPermissionsFor(roles)
	}
	// A verified super_admin is the platform's own operator and holds every platform
	// permission. Other platform roles carry only the permissions their token lists.
	if hasSuperAdmin(roles) && !slices.Contains(permissions, "*") {
		permissions = append(permissions, "*")
	}

	return &httpx.Principal{
		Subject:     toString(claims["sub"]),
		TenantID:    tenant,
		Branches:    branches,
		Roles:       roles,
		Permissions: permissions,
		Admin:       admin,
		Platform:    platform,
	}, nil
}

// hasSuperAdmin reports the exact super_admin role, ignoring case and surrounding space.
func hasSuperAdmin(roles []string) bool {
	for _, r := range roles {
		if strings.EqualFold(strings.TrimSpace(r), "super_admin") {
			return true
		}
	}
	return false
}

// isPlatformRoleSet reports whether the token carries a platform role.
func isPlatformRoleSet(roles []string) bool {
	for _, r := range roles {
		role := strings.ToLower(strings.TrimSpace(r))
		if role == "super_admin" || role == "platform" || strings.HasPrefix(role, "platform_") {
			return true
		}
	}
	return false
}

func bearerToken(r *http.Request) (string, error) {
	h := strings.TrimSpace(r.Header.Get("Authorization"))
	if h == "" {
		return "", ErrMissingToken
	}
	parts := strings.Fields(h)
	if len(parts) != 2 || !strings.EqualFold(parts[0], "Bearer") {
		return "", ErrMalformedToken
	}
	tok := parts[1]
	if tok == "" {
		return "", ErrMalformedToken
	}
	return tok, nil
}

func toString(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case fmt.Stringer:
		return x.String()
	}
	return ""
}

func toStringSlice(v any) []string {
	switch x := v.(type) {
	case []any:
		out := make([]string, 0, len(x))
		for _, e := range x {
			if s, ok := e.(string); ok && strings.TrimSpace(s) != "" {
				out = append(out, s)
			}
		}
		return out
	case []string:
		out := make([]string, 0, len(x))
		for _, s := range x {
			if strings.TrimSpace(s) != "" {
				out = append(out, s)
			}
		}
		return out
	}
	return nil
}

var (
	_ KeySource           = (*httpKeySource)(nil)
	_ httpx.Authenticator = (*OIDCAuthenticator)(nil)
	_                     = slices.Contains[[]string]
)
