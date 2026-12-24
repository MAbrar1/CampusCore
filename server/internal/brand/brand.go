// Package brand stores tenant brand versions and publishes them only after
// the same WCAG contrast gate used for design tokens passes.
//
// A brand version contains the tenant's Latin and Urdu names, logo reference,
// primary colour, and receipt/ID footers. Platform chrome stays owned by
// CampusCore and is never part of this model.
package brand

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

var (
	// ErrInvalid marks invalid brand input.
	ErrInvalid = errors.New("invalid brand")
	// ErrContrast marks a colour that fails the contrast gate.
	ErrContrast = errors.New("brand contrast failed")
	// ErrNotFound marks a missing tenant brand or version.
	ErrNotFound = errors.New("brand version not found")
	// ErrStore marks a missing or failing brand store.
	ErrStore = errors.New("brand store not configured")
)

// ValidationError wraps ErrInvalid with a safe user-facing detail.
type ValidationError struct{ Detail string }

func (e *ValidationError) Error() string { return e.Detail }

// Unwrap lets callers test errors.Is(err, ErrInvalid).
func (e *ValidationError) Unwrap() error { return ErrInvalid }

// Version is one immutable published brand version for a tenant.
type Version struct {
	Version       int       `json:"version"`
	TenantID      string    `json:"tenantId"`
	NameLatin     string    `json:"nameLatin"`
	NameUrdu      string    `json:"nameUrdu"`
	LogoURL       string    `json:"logoUrl"`
	PrimaryColor  string    `json:"primaryColor"`
	ReceiptFooter string    `json:"receiptFooter,omitempty"`
	IDFooter      string    `json:"idFooter,omitempty"`
	PublishedAt   time.Time `json:"publishedAt"`
	PublishedBy   string    `json:"publishedBy"`
	Active        bool      `json:"active"`
}

// PublishInput is the draft identity a tenant administrator publishes.
type PublishInput struct {
	TenantID      string
	NameLatin     string
	NameUrdu      string
	LogoURL       string
	PrimaryColor  string
	ReceiptFooter string
	IDFooter      string
	Actor         string
}

// Store keeps versions per tenant. Version numbers are allocated per tenant.
type Store interface {
	SaveVersion(ctx context.Context, version Version) (Version, error)
	ListVersions(ctx context.Context, tenantID string) ([]Version, error)
	Active(ctx context.Context, tenantID string) (Version, error)
	Rollback(ctx context.Context, tenantID string, version int, actor string) (Version, error)
}

// Service validates and publishes brand versions.
type Service struct {
	Store Store
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

// Publish validates identity fields, runs the contrast gate, appends a new
// version and makes it active.
func (s *Service) Publish(ctx context.Context, in PublishInput) (Version, error) {
	if s == nil || s.Store == nil {
		return Version{}, ErrStore
	}
	tenant := strings.TrimSpace(in.TenantID)
	if tenant == "" {
		return Version{}, &ValidationError{Detail: "tenantId is required."}
	}
	actor := strings.TrimSpace(in.Actor)
	if actor == "" {
		return Version{}, &ValidationError{Detail: "actor is required."}
	}
	latin := strings.TrimSpace(in.NameLatin)
	urdu := strings.TrimSpace(in.NameUrdu)
	logo := strings.TrimSpace(in.LogoURL)
	switch {
	case latin == "":
		return Version{}, &ValidationError{Detail: "Latin school name is required."}
	case urdu == "":
		return Version{}, &ValidationError{Detail: "Urdu school name is required."}
	case logo == "":
		return Version{}, &ValidationError{Detail: "Logo URL or object key is required."}
	case utf8.RuneCountInString(latin) > 200 || utf8.RuneCountInString(urdu) > 200:
		return Version{}, &ValidationError{Detail: "School names must be at most 200 characters."}
	case len(logo) > 2048:
		return Version{}, &ValidationError{Detail: "Logo URL or object key is too long."}
	}
	receiptFooter := strings.TrimSpace(in.ReceiptFooter)
	idFooter := strings.TrimSpace(in.IDFooter)
	if utf8.RuneCountInString(receiptFooter) > 300 || utf8.RuneCountInString(idFooter) > 300 {
		return Version{}, &ValidationError{Detail: "Footers must be at most 300 characters."}
	}
	primary, err := NormalizeHexColor(in.PrimaryColor)
	if err != nil {
		return Version{}, &ValidationError{Detail: err.Error()}
	}
	report, err := EvaluateBrandContrast(primary)
	if err != nil {
		return Version{}, &ValidationError{Detail: err.Error()}
	}
	if !report.Passed {
		return Version{}, &ContrastError{
			Report: report,
			Detail: contrastFailureDetail(primary, report),
		}
	}
	version := Version{
		TenantID: tenant, NameLatin: latin, NameUrdu: urdu, LogoURL: logo,
		PrimaryColor: primary, ReceiptFooter: receiptFooter, IDFooter: idFooter,
		PublishedAt: s.now(), PublishedBy: actor,
	}
	saved, err := s.Store.SaveVersion(ctx, version)
	if err != nil {
		if errors.Is(err, ErrInvalid) || errors.Is(err, ErrNotFound) {
			return Version{}, err
		}
		return Version{}, fmt.Errorf("%w: %v", ErrStore, err)
	}
	return saved, nil
}

// List returns all versions for a tenant in ascending version order.
func (s *Service) List(ctx context.Context, tenantID string) ([]Version, error) {
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return nil, &ValidationError{Detail: "tenantId is required."}
	}
	versions, err := s.Store.ListVersions(ctx, tenant)
	if err != nil {
		return nil, err
	}
	if versions == nil {
		versions = []Version{}
	}
	return versions, nil
}

// Active returns the currently published version for a tenant.
func (s *Service) Active(ctx context.Context, tenantID string) (Version, error) {
	if s == nil || s.Store == nil {
		return Version{}, ErrStore
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return Version{}, &ValidationError{Detail: "tenantId is required."}
	}
	return s.Store.Active(ctx, tenant)
}

// Rollback makes an earlier version active again without deleting history.
// The actor is recorded on the append-only activation log.
func (s *Service) Rollback(ctx context.Context, tenantID string, version int, actor string) (Version, error) {
	if s == nil || s.Store == nil {
		return Version{}, ErrStore
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return Version{}, &ValidationError{Detail: "tenantId is required."}
	}
	publisher := strings.TrimSpace(actor)
	if publisher == "" {
		return Version{}, &ValidationError{Detail: "actor is required."}
	}
	if version < 1 {
		return Version{}, &ValidationError{Detail: "version must be a positive integer."}
	}
	rolledBack, err := s.Store.Rollback(ctx, tenant, version, publisher)
	if err != nil {
		return Version{}, err
	}
	return rolledBack, nil
}
