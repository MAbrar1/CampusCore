package identity

import (
	"sort"
	"strings"
)

// TenantRolePermissions is the canonical tenant role → permission set. A tenant token
// therefore no longer needs to enumerate permissions: the verified role expands here,
// once, and policy.Decide still makes every decision from the resulting permission set.
//
// Only permissions that appear in docs/architecture/ROLES_AND_PERMISSIONS.md are listed;
// a role gains more as its feature slice lands. Tenant roles can never carry a platform
// permission (policy.Decide also refuses platform actions from a non-platform principal).
var TenantRolePermissions = map[string][]string{
	// The school's own administrator manages everything inside the tenant.
	"tenant_admin": {"*"},

	// Documented cash, fee, ledger, owner-finance and student defaults.
	"principal": {
		"admissions.read", "admissions.write", "ai.manage", "ai.read", "ai.review", "ai.use",
		"attendance.read", "attendance.write",
		"cash.approve_expense", "cash.receive", "cash.reopen", "cash.history", "ledger.read",
		"marks.read", "marks.write", "notices.read", "notices.write",
		"consent.read", "consent.write", "dsr.read", "dsr.write", "golive.approve", "golive.read", "golive.write", "hostel.approve", "hostel.read", "hostel.write", "legal.read", "legal.write", "library.read", "lifecycle.purge.approve", "lifecycle.read", "lifecycle.write", "multibranch.approve", "multibranch.read", "multibranch.write", "payroll.approve", "payroll.read", "policy.read", "policy.write", "principal.read", "principal.write", "public.read", "public.write", "fees.defaulter.read", "fees.defaulter.manage", "safety.incidents.read",
		"stores.override", "stores.read", "stores.sell", "students.read", "students.write", "transport.read", "visitors.read",
	},
	"accountant": {
		"ai.read", "ai.use", "golive.read", "lifecycle.read", "multibranch.approve", "multibranch.read", "multibranch.write", "cash.approve_expense", "cash.receive", "cash.history", "owner_draw.read", "owner_draw.post",
		"fees.voucher.read", "fees.voucher.generate", "fees.reversal.post", "fees.void.request", "fees.defaulter.read", "fees.defaulter.manage",
		"ledger.post", "ledger.read", "payroll.approve", "payroll.read", "policy.read", "students.read",
	},
	"fee_cashier":    {"ai.read", "ai.use", "cash.close", "fees.defaulter.manage", "fees.defaulter.read", "fees.voucher.read", "fees.void.request", "policy.read", "stores.read", "stores.sell", "stores.wallet", "students.read"},
	"vice_principal": {"admissions.read", "ai.read", "ai.review", "ai.use", "attendance.read", "attendance.write", "hostel.read", "hostel.write", "lifecycle.read", "marks.read", "marks.write", "notices.read", "notices.write", "policy.read", "students.read"},
	"auditor":        {"admissions.read", "ai.read", "attendance.read", "consent.read", "dsr.read", "fees.defaulter.read", "fees.voucher.read", "cash.history", "golive.read", "hostel.read", "ledger.read", "legal.read", "library.read", "lifecycle.read", "multibranch.read", "notices.read", "payroll.read", "policy.read", "principal.read", "public.read", "safety.incidents.read", "staff.read", "stores.read", "students.read", "transport.read", "visitors.read"},

	// Roles whose powers are not yet expressed as flat permission codes.
	"branch_manager":     {"admissions.read", "admissions.write", "ai.read", "ai.review", "ai.use", "attendance.read", "attendance.write", "consent.read", "consent.write", "dsr.read", "dsr.write", "fees.defaulter.read", "golive.approve", "golive.read", "golive.write", "hostel.approve", "hostel.read", "hostel.write", "legal.read", "library.read", "lifecycle.read", "lifecycle.write", "multibranch.read", "marks.read", "marks.write", "notices.read", "notices.write", "policy.read", "principal.read", "public.read", "safety.incidents.read", "settings.read", "stores.override", "stores.read", "stores.sell", "students.read", "students.write", "transport.read", "visitors.read"},
	"admissions_officer": {"admissions.read", "admissions.write", "ai.read", "ai.use", "policy.read", "public.read", "students.read", "students.write"},
	"registrar":          {"admissions.read", "admissions.write", "ai.read", "ai.use", "attendance.read", "golive.read", "golive.write", "lifecycle.read", "lifecycle.write", "policy.read", "students.read", "students.write"},
	"hr_manager":         {"payroll.read", "payroll.write", "policy.read", "policy.write", "staff.read", "staff.write", "students.read"},
	"teacher":            {"ai.read", "ai.use", "attendance.read", "attendance.write", "marks.read", "marks.write", "policy.read", "students.read"},
	"librarian":          {"library.read", "library.write", "policy.read", "students.read", "visitors.read", "visitors.write"},
	"transport_manager":  {"policy.read", "students.read", "transport.read", "transport.write", "transport.track", "transport.scan"},
	"gate_officer":       {"attendance.read", "gate.scan", "hostel.read", "library.read", "policy.read", "students.read", "transport.scan", "visitors.read", "visitors.write"},
	"wellbeing_officer":  {"consent.read", "policy.read", "safety.incidents.read", "safety.incidents.write", "safety.protection.read", "safety.protection.write", "safety.counselling.read", "safety.counselling.write", "safety.health.read", "safety.health.write", "students.read"},
	"store_keeper":       {"policy.read", "stores.read", "stores.sell", "stores.wallet", "stores.write", "students.read"},
	"front_desk":         {"notices.read", "notices.write", "admissions.read", "admissions.write", "policy.read", "public.read", "students.read"},
	"guardian":           {"hostel.approve"},
	"student":            {},
}

// Every staff role that can open a desktop workspace gets the SLC-002 read and
// manage permissions. The tenant admin already holds the wildcard; guardian and
// student roles do not use the staff desktop workspace.
func init() {
	for role := range TenantRolePermissions {
		switch role {
		case "tenant_admin", "guardian", "student":
			continue
		}
		TenantRolePermissions[role] = append(TenantRolePermissions[role], "desktop.workspace.read", "desktop.workspace.manage")
	}
}

// TenantPermissionsFor expands verified tenant roles into a sorted, de-duplicated
// permission set. Unknown roles contribute nothing; they never widen access.
func TenantPermissionsFor(roles []string) []string {
	seen := map[string]struct{}{}
	for _, raw := range roles {
		role := strings.ToLower(strings.TrimSpace(raw))
		for _, perm := range TenantRolePermissions[role] {
			if p := strings.TrimSpace(perm); p != "" {
				seen[p] = struct{}{}
			}
		}
	}
	out := make([]string, 0, len(seen))
	for perm := range seen {
		out = append(out, perm)
	}
	sort.Strings(out)
	return out
}
