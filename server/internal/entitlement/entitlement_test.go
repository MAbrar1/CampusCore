package entitlement

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

func testPlan() Plan {
	return Plan{
		Code: "trial",
		Limits: Limits{
			Students: 150, Branches: 1, Desktops: 2, Mobiles: 3, StorageGB: 2,
		},
		Features:    map[string]bool{"live_payments": false, "watermark": true},
		Permissions: []string{"branch.request"},
	}
}

func newService(t *testing.T) (*Service, *MemoryStore) {
	t.Helper()
	store := NewMemoryStore()
	svc := &Service{
		Store:  store,
		Signer: &HMACSigner{Key: []byte(strings.Repeat("k", 32))},
		Now:    func() time.Time { return time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC) },
	}
	return svc, store
}

func TestHashCoversPolicyOnly(t *testing.T) {
	base := HashOf(testPlan())

	same := testPlan()
	same.Permissions = []string{"branch.request", "branch.request"}
	if got := HashOf(same); got != base {
		t.Fatalf("duplicate permission changed the hash: %s != %s", got, base)
	}

	bigger := testPlan()
	bigger.Limits.Students = 200
	if got := HashOf(bigger); got == base {
		t.Fatal("changing a limit must change the hash")
	}

	feature := testPlan()
	feature.Features = map[string]bool{"watermark": false}
	if HashOf(feature) == base {
		t.Fatal("changing a feature must change the hash")
	}

	// Map iteration order must never leak into the hash.
	for i := 0; i < 50; i++ {
		p := testPlan()
		p.Features["extra"] = i%2 == 0
		_ = HashOf(p)
	}
	p1, p2 := testPlan(), testPlan()
	p1.Features["a"], p1.Features["z"] = true, false
	p2.Features["z"], p2.Features["a"] = false, true
	if HashOf(p1) != HashOf(p2) {
		t.Fatal("hash depends on map order")
	}
}

func TestPublishVersionsSignsAndPersists(t *testing.T) {
	svc, store := newService(t)
	ctx := context.Background()
	tenant := "11111111-1111-4111-8111-111111111111"

	if _, err := svc.Get(ctx, tenant); !errors.Is(err, ErrNoSnapshot) {
		t.Fatalf("before publish: %v", err)
	}

	first, err := svc.Publish(ctx, tenant, testPlan(), "trial_policy")
	if err != nil {
		t.Fatalf("publish: %v", err)
	}
	if first.Version != 1 || first.KeyID == "" || first.Hash != HashOf(testPlan()) {
		t.Fatalf("first snapshot: %+v", first)
	}

	second, err := svc.Publish(ctx, tenant, testPlan(), "plan")
	if err != nil {
		t.Fatalf("republish: %v", err)
	}
	if second.Version != 2 || second.Hash != first.Hash {
		t.Fatalf("same limits must keep the hash and bump the version: %+v", second)
	}

	grown := testPlan()
	grown.Limits.Branches = 3
	third, err := svc.Publish(ctx, tenant, grown, "plan")
	if err != nil {
		t.Fatalf("grow: %v", err)
	}
	if third.Hash == first.Hash {
		t.Fatal("a limit change must change the hash")
	}

	latest, err := svc.Get(ctx, tenant)
	if err != nil || latest.Version != 3 || latest.Limits.Branches != 3 {
		t.Fatalf("latest: %+v %v", latest, err)
	}
	if got := len(store.History(tenant)); got != 3 {
		t.Fatalf("history: %d", got)
	}
}

func TestSimulationChangesNothing(t *testing.T) {
	svc, store := newService(t)
	ctx := context.Background()
	tenant := "22222222-2222-4222-8222-222222222222"

	if _, err := svc.Publish(ctx, tenant, testPlan(), "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}
	grown := testPlan()
	grown.Limits.Students = 500

	sim, err := svc.Simulate(ctx, tenant, grown)
	if err != nil {
		t.Fatalf("simulate: %v", err)
	}
	if sim.Current == nil || sim.Current.Limits.Students != 150 {
		t.Fatalf("current: %+v", sim.Current)
	}
	if sim.Proposed.Limits.Students != 500 || sim.Proposed.Version != 2 {
		t.Fatalf("proposed: %+v", sim.Proposed)
	}
	if sim.HashFrom == "" || sim.HashFrom == sim.Proposed.Hash {
		t.Fatalf("hashes: from %q to %q", sim.HashFrom, sim.Proposed.Hash)
	}
	found := false
	for _, c := range sim.Changes {
		if c.Field == "limits.students" {
			found = true
			if c.From != 150 || c.To != 500 {
				t.Fatalf("change: %+v", c)
			}
		}
	}
	if !found {
		t.Fatalf("student change missing: %+v", sim.Changes)
	}

	after, _ := svc.Get(ctx, tenant)
	if after.Version != 1 || after.Limits.Students != 150 {
		t.Fatalf("simulation wrote: %+v", after)
	}
	if got := len(store.History(tenant)); got != 1 {
		t.Fatalf("simulation added a snapshot: %d", got)
	}
}

func TestCapRefusesAndNamesTheCap(t *testing.T) {
	svc, _ := newService(t)
	ctx := context.Background()
	tenant := "33333333-3333-4333-8333-333333333333"
	if _, err := svc.Publish(ctx, tenant, testPlan(), "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}

	// At the boundary is allowed; one more is refused.
	if err := svc.EnsureCap(ctx, tenant, CapBranches, 0, 1); err != nil {
		t.Fatalf("first branch: %v", err)
	}
	err := svc.EnsureCap(ctx, tenant, CapBranches, 1, 1)
	if !errors.Is(err, ErrCap) {
		t.Fatalf("second branch: %v", err)
	}
	var capErr *CapError
	if !errors.As(err, &capErr) || capErr.Cap != CapBranches || capErr.Limit != 1 {
		t.Fatalf("cap error: %#v", err)
	}
	if !strings.Contains(err.Error(), "branches cap of 1") {
		t.Fatalf("message: %v", err)
	}

	if err := svc.EnsureCap(ctx, tenant, CapStudents, 149, 1); err != nil {
		t.Fatalf("student boundary: %v", err)
	}
	if err := svc.EnsureCap(ctx, tenant, CapStudents, 150, 1); !errors.Is(err, ErrCap) {
		t.Fatalf("student over: %v", err)
	}
	if err := svc.EnsureCap(ctx, tenant, Cap("unicorns"), 0, 1); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown cap: %v", err)
	}
}

func TestZeroLimitIsACapNotUnlimited(t *testing.T) {
	svc, _ := newService(t)
	ctx := context.Background()
	tenant := "44444444-4444-4444-8444-444444444444"
	plan := testPlan()
	plan.Limits.Branches = 0
	if _, err := svc.Publish(ctx, tenant, plan, "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}
	if err := svc.EnsureCap(ctx, tenant, CapBranches, 0, 1); !errors.Is(err, ErrCap) {
		t.Fatalf("zero cap: %v", err)
	}
}

func TestPublishRequiresASigner(t *testing.T) {
	store := NewMemoryStore()
	svc := &Service{Store: store}
	if _, err := svc.Publish(context.Background(), "55555555-5555-4555-8555-555555555555", testPlan(), "plan"); !errors.Is(err, ErrSigningNotConfigured) {
		t.Fatalf("publish without signer: %v", err)
	}
	if got := len(store.History("55555555-5555-4555-8555-555555555555")); got != 0 {
		t.Fatalf("unsigned snapshot stored: %d", got)
	}

	short := &HMACSigner{Key: []byte("too-short")}
	if _, _, err := short.Sign([]byte("payload")); !errors.Is(err, ErrSigningNotConfigured) {
		t.Fatalf("short key: %v", err)
	}
}

func TestNegativeLimitsRejected(t *testing.T) {
	svc, _ := newService(t)
	plan := testPlan()
	plan.Limits.Students = -1
	_, err := svc.Publish(context.Background(), "66666666-6666-4666-8666-666666666666", plan, "plan")
	if !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative limit: %v", err)
	}
}

func TestPlanFromTrialIsASnapshotLikeAnyPlan(t *testing.T) {
	plan := PlanFromTrial("trial", TrialPolicy{
		MaxStudents: 150, MaxBranches: 1, MaxDesktops: 2, MaxMobiles: 3, StorageGB: 2,
		MessagingOn: false, LivePayments: false, Watermark: true,
	}, []string{"branch.request"})

	if plan.Code != "trial" || plan.Limits.Students != 150 || plan.Limits.Branches != 1 {
		t.Fatalf("limits: %+v", plan)
	}
	if plan.Features["live_payments"] || !plan.Features["watermark"] {
		t.Fatalf("features: %+v", plan.Features)
	}
	if plan.Permissions[0] != "branch.request" {
		t.Fatalf("permissions: %v", plan.Permissions)
	}

	svc, _ := newService(t)
	ctx := context.Background()
	tenant := "99999999-9999-4999-8999-999999999999"
	snap, err := svc.Publish(ctx, tenant, plan, "trial_policy")
	if err != nil {
		t.Fatalf("publish trial: %v", err)
	}
	if snap.Source != "trial_policy" || snap.Hash != HashOf(plan) {
		t.Fatalf("snapshot: %+v", snap)
	}
	if err := svc.EnsureCap(ctx, tenant, CapBranches, 1, 1); !errors.Is(err, ErrCap) {
		t.Fatalf("trial cap: %v", err)
	}
}

func TestVersionBumpKeepsHash(t *testing.T) {
	// The signature covers policy and issue time, so the hash is independent of the version.
	svc, store := newService(t)
	ctx := context.Background()
	tenant := "77777777-7777-4777-8777-777777777777"
	if _, err := svc.Publish(ctx, tenant, testPlan(), "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}
	if _, err := svc.Publish(ctx, tenant, testPlan(), "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}
	history := store.History(tenant)
	if len(history) != 2 || history[0].Hash != history[1].Hash {
		t.Fatalf("versions: %+v", history)
	}
	if history[1].Version != 2 {
		t.Fatalf("version: %d", history[1].Version)
	}
}
