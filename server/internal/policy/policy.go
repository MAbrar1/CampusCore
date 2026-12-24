// Package policy decides allow/deny from principal, action, resource, entitlements
// and state. It is pure and allocation-light: no I/O, and safe for concurrent
// reads/writes on policy configuration.
package policy

import (
	"strings"
	"sync"
)

// Principal is the verified actor. Permissions is the effective permission set
// for the requested scope. Platform is true only for platform roles.
type Principal struct {
	Subject     string
	TenantID    string
	BranchID    string
	Permissions []string
	Platform    bool
}

// Resource identifies the target of the action.
type Resource struct {
	TenantID string
	BranchID string
	Type     string
	ID       string
}

// Entitlements are the plan/feature caps applied to the tenant.
type Entitlements struct {
	PlanPermissions []string
	Features        map[string]bool
}

// State is the entity state when it affects the decision (e.g. "closed").
type State string

// Decision is the outcome. Reason is a stable code on deny (empty on allow).
// DualControl is set when the action is high-risk and requires a second
// approval even though the first actor is permitted.
type Decision struct {
	Allow       bool
	Reason      string
	DualControl bool
}

var (
	cfgMu sync.RWMutex

	// HighRiskActions can be replaced or updated; defaults cover money, role
	// grants, exports, and destructive/admin transitions.
	HighRiskActions = map[string]struct{}{
		"cash.reopen":     {},
		"owner_draw.post": {},
		"role.grant":      {},
		"role.revoke":     {},
		"data.export":     {},
		"tenant.disable":  {},
		"branch.delete":   {},
	}

	// featureFor maps a normalized action to a required feature flag, if any.
	featureFor = map[string]string{}
)

// SetHighRiskActions replaces the high-risk action set safely for concurrent callers.
func SetHighRiskActions(actions map[string]struct{}) {
	next := make(map[string]struct{}, len(actions))
	for act := range actions {
		norm := strings.TrimSpace(act)
		if norm != "" {
			next[norm] = struct{}{}
		}
	}
	cfgMu.Lock()
	HighRiskActions = next
	cfgMu.Unlock()
}

func isHighRisk(action string) bool {
	cfgMu.RLock()
	_, ok := HighRiskActions[action]
	cfgMu.RUnlock()
	return ok
}

// SetFeatureRequirement registers or clears a feature gate for an action.
func SetFeatureRequirement(action, feature string) {
	act := strings.TrimSpace(action)
	if act == "" {
		return
	}
	feat := strings.TrimSpace(feature)
	cfgMu.Lock()
	if feat == "" {
		delete(featureFor, act)
	} else {
		featureFor[act] = feat
	}
	cfgMu.Unlock()
}

func requiredFeature(action string) (string, bool) {
	cfgMu.RLock()
	feat, ok := featureFor[action]
	cfgMu.RUnlock()
	return feat, ok
}

// Decide returns allow/deny with a reason code.
func Decide(p *Principal, action string, resource Resource, ent Entitlements, state State) Decision {
	if p == nil {
		return Decision{Allow: false, Reason: "principal_missing"}
	}
	act := strings.TrimSpace(action)
	if act == "" {
		return Decision{Allow: false, Reason: "action_missing"}
	}

	// Platform actions require a platform principal.
	if isPlatformAction(act) && !p.Platform {
		return Decision{Allow: false, Reason: "platform_permission_denied"}
	}

	// Tenant scope: a tenant principal may only act within its tenant.
	if !p.Platform {
		if strings.TrimSpace(p.TenantID) == "" || p.TenantID != strings.TrimSpace(resource.TenantID) {
			return Decision{Allow: false, Reason: "tenant_scope"}
		}

		// Branch scope: matching branch, or explicit wildcard grant ("*" or "<action>:*").
		resBranch := strings.TrimSpace(resource.BranchID)
		pBranch := strings.TrimSpace(p.BranchID)
		if resBranch != "" && pBranch != "" && pBranch != resBranch {
			if !hasPerm(p.Permissions, "*") && !hasPerm(p.Permissions, act+":*") {
				return Decision{Allow: false, Reason: "branch_scope"}
			}
		}
	}

	// Permission held?
	if !hasPerm(p.Permissions, act) && !hasPerm(p.Permissions, "*") {
		return Decision{Allow: false, Reason: "permission_missing"}
	}

	// Plan cap.
	if len(ent.PlanPermissions) > 0 && !hasPerm(ent.PlanPermissions, act) && !hasPerm(ent.PlanPermissions, "*") {
		return Decision{Allow: false, Reason: "plan_cap"}
	}

	// Feature gate.
	if feat, ok := requiredFeature(act); ok {
		if !ent.Features[feat] {
			return Decision{Allow: false, Reason: "feature_disabled"}
		}
	}

	// State-based guards (e.g., cannot mutate a closed day).
	if strings.EqualFold(strings.TrimSpace(string(state)), "closed") && isMutating(act) {
		return Decision{Allow: false, Reason: "state_closed"}
	}

	return Decision{
		Allow:       true,
		DualControl: isHighRisk(act),
	}
}

func isPlatformAction(action string) bool {
	return strings.HasPrefix(action, "platform.")
}

func isMutating(action string) bool {
	return !strings.HasPrefix(action, "read") &&
		!strings.HasPrefix(action, "list") &&
		!strings.HasPrefix(action, "view") &&
		!strings.HasPrefix(action, "audit.read")
}

func hasPerm(perms []string, want string) bool {
	for _, perm := range perms {
		if strings.TrimSpace(perm) == want {
			return true
		}
	}
	return false
}

// CanGrant reports whether granter may grant all of requested. A granter must
// hold every requested permission; tenant granters cannot grant platform
// permissions; no one grants what the plan forbids.
func CanGrant(granter Principal, requested []string, plan Entitlements) bool {
	hasWildcard := hasPerm(granter.Permissions, "*")
	hasPlanWildcard := len(plan.PlanPermissions) > 0 && hasPerm(plan.PlanPermissions, "*")

	for _, req := range requested {
		r := strings.TrimSpace(req)
		if r == "" {
			return false
		}
		if !granter.Platform && isPlatformAction(r) {
			return false
		}
		if !hasWildcard && !hasPerm(granter.Permissions, r) {
			return false
		}
		if len(plan.PlanPermissions) > 0 && !hasPlanWildcard && !hasPerm(plan.PlanPermissions, r) {
			return false
		}
	}
	return true
}

// CapByPlan filters permissions to those allowed by the plan while preserving order
// and removing duplicates.
func CapByPlan(perms []string, plan Entitlements) []string {
	seen := make(map[string]struct{}, len(perms))
	if len(plan.PlanPermissions) == 0 {
		out := make([]string, 0, len(perms))
		for _, p := range perms {
			norm := strings.TrimSpace(p)
			if norm == "" {
				continue
			}
			if _, exists := seen[norm]; exists {
				continue
			}
			seen[norm] = struct{}{}
			out = append(out, norm)
		}
		return out
	}

	hasWildcard := hasPerm(plan.PlanPermissions, "*")
	out := make([]string, 0, len(perms))
	for _, p := range perms {
		norm := strings.TrimSpace(p)
		if norm == "" {
			continue
		}
		if !hasWildcard && !hasPerm(plan.PlanPermissions, norm) {
			continue
		}
		if _, exists := seen[norm]; exists {
			continue
		}
		seen[norm] = struct{}{}
		out = append(out, norm)
	}
	return out
}
