package policy

import (
	"testing"
)

func TestDecide_Table(t *testing.T) {
	admin := &Principal{Subject: "u", TenantID: "t1", BranchID: "b1", Permissions: []string{"fees.read", "cash.close"}, Platform: false}
	platform := &Principal{Subject: "p", TenantID: "t1", Permissions: []string{"platform.release"}, Platform: true}
	ent := Entitlements{PlanPermissions: []string{"fees.read", "cash.close", "platform.release"}}

	cases := []struct {
		name     string
		p        *Principal
		action   string
		resource Resource
		ent      Entitlements
		state    State
		want     bool
		reason   string
	}{
		{"nil principal", nil, "fees.read", Resource{TenantID: "t1"}, ent, "", false, "principal_missing"},
		{"empty action", admin, "", Resource{TenantID: "t1"}, ent, "", false, "action_missing"},
		{"allowed", admin, "fees.read", Resource{TenantID: "t1", BranchID: "b1"}, ent, "", true, ""},
		{"permission missing", admin, "fees.write", Resource{TenantID: "t1"}, ent, "", false, "permission_missing"},
		{"tenant scope", admin, "fees.read", Resource{TenantID: "t2"}, ent, "", false, "tenant_scope"},
		{"branch scope", admin, "fees.read", Resource{TenantID: "t1", BranchID: "b2"}, ent, "", false, "branch_scope"},
		{"plan cap", admin, "cash.close", Resource{TenantID: "t1"}, Entitlements{PlanPermissions: []string{"fees.read"}}, "", false, "plan_cap"},
		{"state closed", admin, "cash.close", Resource{TenantID: "t1"}, ent, "closed", false, "state_closed"},
		{"platform action by tenant", admin, "platform.release", Resource{TenantID: "t1"}, ent, "", false, "platform_permission_denied"},
		{"platform action by platform", platform, "platform.release", Resource{TenantID: "t1"}, ent, "", true, ""},
		{"high risk marker", admin, "cash.reopen", Resource{TenantID: "t1"}, Entitlements{PlanPermissions: []string{"cash.reopen"}}, "", false, "permission_missing"},
	}
	// grant cash.reopen to admin for the marker case
	admin2 := &Principal{Subject: "u2", TenantID: "t1", BranchID: "b1", Permissions: []string{"cash.reopen"}, Platform: false}
	cases = append(cases, struct {
		name     string
		p        *Principal
		action   string
		resource Resource
		ent      Entitlements
		state    State
		want     bool
		reason   string
	}{"high risk allowed+marker", admin2, "cash.reopen", Resource{TenantID: "t1"}, Entitlements{PlanPermissions: []string{"cash.reopen"}}, "", true, ""})

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			d := Decide(tc.p, tc.action, tc.resource, tc.ent, tc.state)
			if d.Allow != tc.want {
				t.Fatalf("allow: got %v want %v (reason=%s)", d.Allow, tc.want, d.Reason)
			}
			if d.Reason != tc.reason {
				t.Fatalf("reason: got %q want %q", d.Reason, tc.reason)
			}
			if tc.want && isHighRisk(tc.action) && !d.DualControl {
				t.Fatalf("expected dual-control marker for %s", tc.action)
			}
		})
	}
}

// Property: no tenant role yields a platform permission.
func TestProperty_NoTenantPlatformPermission(t *testing.T) {
	actions := []string{"platform.release", "platform.billing", "platform.security", "platform.audit.read"}
	for _, a := range actions {
		for i := 0; i < 50; i++ {
			p := &Principal{Subject: "u", TenantID: "t1", Permissions: []string{a}, Platform: false}
			d := Decide(p, a, Resource{TenantID: "t1"}, Entitlements{PlanPermissions: []string{a}}, "")
			if d.Allow {
				t.Fatalf("tenant principal allowed platform action %s", a)
			}
			if d.Reason != "platform_permission_denied" {
				t.Fatalf("wrong reason for %s: %s", a, d.Reason)
			}
		}
	}
}

func TestCanGrant(t *testing.T) {
	tenant := Principal{Subject: "a", TenantID: "t1", Permissions: []string{"fees.read", "fees.write"}, Platform: false}
	plan := Entitlements{PlanPermissions: []string{"fees.read", "fees.write"}}
	if !CanGrant(tenant, []string{"fees.read"}, plan) {
		t.Fatal("should grant subset")
	}
	if CanGrant(tenant, []string{"platform.release"}, plan) {
		t.Fatal("tenant must not grant platform permission")
	}
	if CanGrant(tenant, []string{"fees.delete"}, plan) {
		t.Fatal("cannot grant unheld permission")
	}
}

func TestCapByPlan(t *testing.T) {
	perms := []string{"fees.read", "fees.write", "fees.delete"}
	plan := Entitlements{PlanPermissions: []string{"fees.read", "fees.write"}}
	got := CapByPlan(perms, plan)
	if len(got) != 2 {
		t.Fatalf("got %v", got)
	}
}
