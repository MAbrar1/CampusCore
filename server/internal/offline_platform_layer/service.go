package offlineplatform

import (
	"context"
	"strings"
	"time"
)

// Store persists OCR confirmations and self-test reports, and reads the tenant
// entitlement and branch membership. Both records are append-only.
type Store interface {
	Entitlement(ctx context.Context, tenantID, branchID string) (Entitlement, error)
	BranchBelongs(ctx context.Context, tenantID, branchID string) (bool, error)
	AppendOCRConfirmation(ctx context.Context, tenantID, actorID string, record OCRConfirmation) (OCRConfirmation, bool, error)
	ListOCRConfirmations(ctx context.Context, tenantID, branchID string) ([]OCRConfirmation, error)
	AppendSelfTest(ctx context.Context, tenantID, actorID string, record SelfTestReport) (SelfTestReport, bool, error)
	LatestSelfTest(ctx context.Context, tenantID, branchID string) (*SelfTestReport, error)
}

// Service applies the OF-03, OF-08 and OF-15 rules over a store.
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

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func scoped(tenantID, branchID string) (string, string, error) {
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", ErrScope
	}
	return tenant, branch, nil
}

func uuidOf(value string) (string, error) {
	trimmed := strings.TrimSpace(value)
	if !isUUID(trimmed) {
		return "", ErrScope
	}
	return trimmed, nil
}

func (s *Service) authorize(ctx context.Context, tenant, branch, action string) error {
	ok, err := s.Store.BranchBelongs(ctx, tenant, branch)
	if err != nil {
		return err
	}
	if !ok {
		return ErrUnknownBranch
	}
	ent, err := s.Store.Entitlement(ctx, tenant, branch)
	if err != nil {
		return err
	}
	return entitlementAllows(ent, action)
}

// TierRegistry returns the generated OF-03 registry with tier counts.
func (s *Service) TierRegistry() Registry {
	return RegistryOf(CatalogueTiers)
}

// ConfirmOCR records one human-confirmed OCR extraction. The operation is
// idempotent by operation id and actor; all fields must be confirmed.
func (s *Service) ConfirmOCR(ctx context.Context, tenantID, actorID string, in OCRConfirmInput) (OCRConfirmation, bool, error) {
	if err := s.requireStore(); err != nil {
		return OCRConfirmation{}, false, err
	}
	tenant, err := uuidOf(tenantID)
	if err != nil {
		return OCRConfirmation{}, false, err
	}
	actor, err := uuidOf(actorID)
	if err != nil {
		return OCRConfirmation{}, false, err
	}
	validated, err := validateOCRInput(in)
	if err != nil {
		return OCRConfirmation{}, false, err
	}
	if err := s.authorize(ctx, tenant, validated.BranchID, ActionWrite); err != nil {
		return OCRConfirmation{}, false, err
	}
	record := OCRConfirmation{
		OperationID:  validated.OperationID,
		BranchID:     validated.BranchID,
		DocumentKind: validated.DocumentKind,
		Fields:       validated.Fields,
		Hash:         hashOf(struct{ Actor, Input string }{actor, hashOf(validated)}),
	}
	return s.Store.AppendOCRConfirmation(ctx, tenant, actor, record)
}

// ListOCRConfirmations returns a branch's append-only OCR evidence.
func (s *Service) ListOCRConfirmations(ctx context.Context, tenantID, branchID string) ([]OCRConfirmation, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch, err := scoped(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	if err := s.authorize(ctx, tenant, branch, ActionRead); err != nil {
		return nil, err
	}
	return s.Store.ListOCRConfirmations(ctx, tenant, branch)
}

// SubmitSelfTest records one self-test report. The server refuses a report
// when any of the eight probes is missing or unobserved, and computes Healthy
// itself. The operation is idempotent by operation id and actor.
func (s *Service) SubmitSelfTest(ctx context.Context, tenantID, actorID string, in SelfTestInput) (SelfTestReport, bool, error) {
	if err := s.requireStore(); err != nil {
		return SelfTestReport{}, false, err
	}
	tenant, err := uuidOf(tenantID)
	if err != nil {
		return SelfTestReport{}, false, err
	}
	actor, err := uuidOf(actorID)
	if err != nil {
		return SelfTestReport{}, false, err
	}
	validated, err := validateSelfTest(in)
	if err != nil {
		return SelfTestReport{}, false, err
	}
	if err := s.authorize(ctx, tenant, validated.BranchID, ActionWrite); err != nil {
		return SelfTestReport{}, false, err
	}
	summary, healthy := selfTestSummary(validated.Checks)
	record := SelfTestReport{
		OperationID: validated.OperationID,
		BranchID:    validated.BranchID,
		DeviceID:    validated.DeviceID,
		Checks:      validated.Checks,
		Summary:     summary,
		Healthy:     healthy,
		Hash:        hashOf(struct{ Actor, Input string }{actor, hashOf(validated)}),
	}
	return s.Store.AppendSelfTest(ctx, tenant, actor, record)
}

// LatestSelfTest returns the newest report for a branch, or nil when none ran.
func (s *Service) LatestSelfTest(ctx context.Context, tenantID, branchID string) (*SelfTestReport, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch, err := scoped(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	if err := s.authorize(ctx, tenant, branch, ActionRead); err != nil {
		return nil, err
	}
	return s.Store.LatestSelfTest(ctx, tenant, branch)
}
