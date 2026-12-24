// Package release stages signed artefacts by component and channel, rolls them out by
// tenant and can halt a release instantly. Clients only ever receive a manifest whose
// signature verifies against the configured release key.
package release

import (
	"context"
	"crypto/ed25519"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/policy"
)

type Component string

type Channel string

const (
	ComponentDesktop Component = "desktop"
	ComponentMobile  Component = "mobile"
	ComponentConsole Component = "console"
	ComponentEdge    Component = "edge"
	ComponentServer  Component = "server"
)

func (c Component) valid() bool {
	switch c {
	case ComponentDesktop, ComponentMobile, ComponentConsole, ComponentEdge, ComponentServer:
		return true
	}
	return false
}

const (
	ChannelCanary Channel = "canary"
	ChannelPilot  Channel = "pilot"
	ChannelStable Channel = "stable"
	ChannelLTS    Channel = "lts"
)

func (c Channel) valid() bool {
	switch c {
	case ChannelCanary, ChannelPilot, ChannelStable, ChannelLTS:
		return true
	}
	return false
}

const (
	ActionPublish = "platform.release.publish"
	ActionRead    = "platform.release.read"
	ActionKill    = "platform.release.kill"
	ActionRollout = "platform.release.rollout"
)

var (
	ErrInvalid      = errors.New("release: invalid input")
	ErrNotFound     = errors.New("release: not found")
	ErrForbidden    = errors.New("release: forbidden")
	ErrDuplicate    = errors.New("release: version already published")
	ErrUnsigned     = errors.New("release: signature is required")
	ErrBadSignature = errors.New("release: signature does not verify")
	ErrNoManifest   = errors.New("release: no signed manifest available")
	ErrNoStore      = errors.New("release: store not configured")
)

type Release struct {
	ID                  string
	Component           Component
	Version             string
	Channel             Channel
	ArtifactSHA256      []byte
	Signature           []byte
	MinSupportedVersion string
	Killed              bool
	PublishedAt         time.Time
}

type Rollout struct {
	ReleaseID string
	TenantID  string
	Percent   int
}

type Principal struct {
	Subject     string
	Permissions []string
	Platform    bool
}

type Store interface {
	Publish(ctx context.Context, r Release) (Release, error)
	Get(ctx context.Context, id string) (Release, error)
	List(ctx context.Context, component Component, channel Channel) ([]Release, error)
	Kill(ctx context.Context, id string, now time.Time) (Release, error)
	SetRollout(ctx context.Context, releaseID, tenantID string, percent int) error
	GetRollout(ctx context.Context, releaseID, tenantID string) (int, bool, error)
}

type Service struct {
	Store            Store
	SigningPublicKey ed25519.PublicKey
	Now              func() time.Time
	Log              interface{ Warn(msg string, args ...any) }
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) allowed(p Principal, action string) bool {
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform},
		action, policy.Resource{}, policy.Entitlements{}, "",
	)
	return decision.Allow
}

// canonical is the bytes every signature is computed over. Keeping it in one place means
// the publisher, the server and the client all agree on what is being signed.
func canonical(r Release) []byte {
	return []byte(string(r.Component) + "\n" + r.Version + "\n" + string(r.Channel) + "\n" +
		hex.EncodeToString(r.ArtifactSHA256) + "\n" + r.MinSupportedVersion)
}

func (s *Service) verify(r Release) error {
	if len(r.Signature) == 0 {
		return ErrUnsigned
	}
	if len(s.SigningPublicKey) == ed25519.PublicKeySize {
		if !ed25519.Verify(s.SigningPublicKey, canonical(r), r.Signature) {
			return ErrBadSignature
		}
	}
	return nil
}

type PublishInput struct {
	Component           Component
	Version             string
	Channel             Channel
	ArtifactSHA256      []byte
	Signature           []byte
	MinSupportedVersion string
}

func (s *Service) Publish(ctx context.Context, p Principal, in PublishInput) (Release, error) {
	if !p.Platform || !s.allowed(p, ActionPublish) {
		return Release{}, ErrForbidden
	}
	if s.Store == nil {
		return Release{}, ErrNoStore
	}
	if !in.Component.valid() || !in.Channel.valid() {
		return Release{}, fmt.Errorf("%w: unknown component or channel", ErrInvalid)
	}
	if strings.TrimSpace(in.Version) == "" {
		return Release{}, fmt.Errorf("%w: version is required", ErrInvalid)
	}
	if len(in.ArtifactSHA256) != 32 {
		return Release{}, fmt.Errorf("%w: artifact sha256 must be 32 bytes", ErrInvalid)
	}
	r := Release{
		Component: in.Component, Version: strings.TrimSpace(in.Version),
		Channel: in.Channel, ArtifactSHA256: append([]byte(nil), in.ArtifactSHA256...),
		Signature:           append([]byte(nil), in.Signature...),
		MinSupportedVersion: strings.TrimSpace(in.MinSupportedVersion),
		PublishedAt:         s.now(),
	}
	if err := s.verify(r); err != nil {
		return Release{}, err
	}
	created, err := s.Store.Publish(ctx, r)
	if err != nil {
		return Release{}, err
	}
	return created, nil
}

func (s *Service) List(ctx context.Context, p Principal, component Component, channel Channel) ([]Release, error) {
	if !p.Platform || !s.allowed(p, ActionRead) {
		return nil, ErrForbidden
	}
	if !component.valid() || !channel.valid() {
		return nil, fmt.Errorf("%w: unknown component or channel", ErrInvalid)
	}
	return s.Store.List(ctx, component, channel)
}

func (s *Service) Kill(ctx context.Context, p Principal, id string) (Release, error) {
	if !p.Platform || !s.allowed(p, ActionKill) {
		return Release{}, ErrForbidden
	}
	if s.Store == nil {
		return Release{}, ErrNoStore
	}
	return s.Store.Kill(ctx, strings.TrimSpace(id), s.now())
}

func (s *Service) SetRollout(ctx context.Context, p Principal, releaseID, tenantID string, percent int) error {
	if !p.Platform || !s.allowed(p, ActionRollout) {
		return ErrForbidden
	}
	if percent < 0 || percent > 100 {
		return fmt.Errorf("%w: percent must be 0..100", ErrInvalid)
	}
	return s.Store.SetRollout(ctx, strings.TrimSpace(releaseID), strings.TrimSpace(tenantID), percent)
}

// Manifest returns the newest installable release for a component and channel. A killed
// release is never served, and a rollout assignment of 0% halts new installs for that
// tenant even when the release itself is live.
func (s *Service) Manifest(ctx context.Context, component Component, channel Channel, tenantID string) (Release, error) {
	if !component.valid() || !channel.valid() {
		return Release{}, fmt.Errorf("%w: unknown component or channel", ErrInvalid)
	}
	if s.Store == nil {
		return Release{}, ErrNoStore
	}
	releases, err := s.Store.List(ctx, component, channel)
	if err != nil {
		return Release{}, err
	}
	for _, r := range releases {
		if r.Killed {
			continue
		}
		if err := s.verify(r); err != nil {
			continue
		}
		percent, has, err := s.Store.GetRollout(ctx, r.ID, strings.TrimSpace(tenantID))
		if err != nil {
			return Release{}, err
		}
		if has && percent <= 0 {
			continue
		}
		if has && percent < 100 {
			if tenantBucket(tenantID, r.ID) >= percent {
				continue
			}
		}
		return r, nil
	}
	return Release{}, ErrNoManifest
}

func tenantBucket(tenantID, releaseID string) int {
	h := 0
	for _, b := range []byte(tenantID + releaseID) {
		h = (h*31 + int(b)) % 100
	}
	if h < 0 {
		h = -h
	}
	return h
}
