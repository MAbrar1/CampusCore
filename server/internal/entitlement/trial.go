package entitlement

import (
	"context"
	"fmt"

	"campuscore/server/internal/trial"
)

// PublishForTrial publishes the snapshot a trial grant implies. It implements
// trial.EntitlementPublisher: the trial package depends only on the interface, so a
// signing failure is reported to the trial's log and never rolls back the state change.
func (s *Service) PublishForTrial(ctx context.Context, tenantID string, days int, p trial.Policy) error {
	plan := PlanFromTrial("trial", TrialPolicy{
		MaxStudents:  p.MaxStudents,
		MaxBranches:  p.MaxBranches,
		MaxDesktops:  p.MaxDesktops,
		MaxMobiles:   p.MaxMobiles,
		StorageGB:    p.StorageGB,
		MessagingOn:  p.MessagingOn,
		LivePayments: p.LivePayments,
		Watermark:    p.Watermark,
		CostCeiling:  p.CostCeilingPK,
	}, nil)
	if days <= 0 {
		return fmt.Errorf("%w: trial days must be positive", ErrInvalid)
	}
	_, err := s.Publish(ctx, tenantID, plan, "trial_policy")
	return err
}
