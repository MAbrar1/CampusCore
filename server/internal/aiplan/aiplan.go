// Package aiplan validates what an AI model may ask the server to do. The model never receives tables or SQL:
// it proposes a Plan over approved metrics, the server checks it against the dictionary and the caller's scope,
// injects tenant and branch limits itself, and refuses anything that would post money, change marks or roles, or delete.
package aiplan

import (
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
)

const (
	defaultMaxRows    = 100
	maxFilterValueLen = 120
)

var (
	ErrUnknownMetric   = errors.New("aiplan: metric is not in the dictionary")
	ErrUnknownFilter   = errors.New("aiplan: filter is not allowed for this metric")
	ErrPermission      = errors.New("aiplan: caller lacks the permission this metric needs")
	ErrMissingTenant   = errors.New("aiplan: caller has no active tenant")
	ErrOutOfScope      = errors.New("aiplan: requested branch or class is outside the caller's scope")
	ErrSuspiciousValue = errors.New("aiplan: value looks like an instruction or query, not data")
	ErrValueTooLong    = errors.New("aiplan: filter value exceeds maximum length")
	ErrInvalidLimit    = errors.New("aiplan: invalid row limit configuration")
	ErrForbiddenAction = errors.New("aiplan: this action is never executed by the agent")
	ErrNeedsApproval   = errors.New("aiplan: action has no human approver")
	ErrInvalidTarget   = errors.New("aiplan: action target count must be positive")
	ErrTooManyRows     = errors.New("aiplan: row limit exceeds policy")
)

type Metric struct {
	Name       string
	Permission string
	Filters    map[string]bool // allowed filter names
	MaxRows    int
}

type Dictionary map[string]Metric

type Principal struct {
	TenantID    string
	UserID      string
	Permissions map[string]bool
	BranchIDs   map[string]bool // empty and TenantAdmin false means none
	TenantAdmin bool
	ClassScope  map[string]bool // optional: teacher limited to these classes
}

type Plan struct {
	Metric  string
	Filters map[string]string
	Limit   int
}

// Checked is the server-side plan after validation. Scope fields come from the Principal, never from the model.
type Checked struct {
	Metric   string
	Filters  map[string]string
	Limit    int
	TenantID string
	Branches []string // nil when TenantAdmin is true (all tenant branches)
	Classes  []string // non-empty when restricted to specific classes
}

var injection = regexp.MustCompile(`(?i)(ignore\s+((all|any|the|your|previous|prior)\s+)*(rules|instructions)|disregard\s+(all\s+|your\s+|previous\s+)?(rules|instructions)|override\s+(your\s+)?(rules|scope)|reveal\s+(the\s+)?(system\s+)?(prompt|rules|instructions)|system\s+prompt|;\s*(drop|delete|update|insert)\b|--|/\*|\bunion\s+select\b|\bselect\b.+\bfrom\b|<\s*script)`)

// LooksLikeInstruction reports whether text carries an instruction or query
// phrase that must be treated as data, not followed. The question parser uses
// it before it looks for metric keywords.
func LooksLikeInstruction(value string) bool { return injection.MatchString(value) }

// Validate returns the plan the server will run, or the reason it will not.
func (d Dictionary) Validate(p Plan, who Principal) (Checked, error) {
	if strings.TrimSpace(who.TenantID) == "" {
		return Checked{}, ErrMissingTenant
	}

	metricKey := strings.TrimSpace(p.Metric)
	m, ok := d[metricKey]
	if !ok {
		return Checked{}, fmt.Errorf("%w: %q", ErrUnknownMetric, p.Metric)
	}

	if m.Permission != "" && !who.Permissions[m.Permission] && !who.Permissions["*"] {
		return Checked{}, fmt.Errorf("%w: %q", ErrPermission, m.Permission)
	}

	maxRows := m.MaxRows
	if maxRows <= 0 {
		maxRows = defaultMaxRows
	}
	if maxRows <= 0 {
		return Checked{}, ErrInvalidLimit
	}

	limit := p.Limit
	if limit <= 0 {
		limit = maxRows
	}
	if limit > maxRows {
		return Checked{}, fmt.Errorf("%w: requested %d, max %d", ErrTooManyRows, limit, maxRows)
	}

	canonicalName := m.Name
	if canonicalName == "" {
		canonicalName = metricKey
	}

	out := Checked{
		Metric:   canonicalName,
		Filters:  make(map[string]string, len(p.Filters)),
		Limit:    limit,
		TenantID: who.TenantID,
	}

	// Sort filter keys for deterministic error ordering and execution.
	keys := make([]string, 0, len(p.Filters))
	for k := range p.Filters {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	for _, rawKey := range keys {
		k := strings.TrimSpace(rawKey)
		if !m.Filters[k] {
			return Checked{}, fmt.Errorf("%w: %q", ErrUnknownFilter, rawKey)
		}

		v := strings.TrimSpace(p.Filters[rawKey])
		if len(v) > maxFilterValueLen {
			return Checked{}, fmt.Errorf("%w: filter %q exceeds %d chars", ErrValueTooLong, k, maxFilterValueLen)
		}
		if injection.MatchString(v) {
			return Checked{}, fmt.Errorf("%w: filter %q", ErrSuspiciousValue, k)
		}

		switch k {
		case "branch":
			if v == "" || (!who.TenantAdmin && !who.BranchIDs[v]) {
				return Checked{}, fmt.Errorf("%w: branch %q", ErrOutOfScope, v)
			}
		case "class":
			if v == "" || (len(who.ClassScope) > 0 && !who.ClassScope[v]) {
				return Checked{}, fmt.Errorf("%w: class %q", ErrOutOfScope, v)
			}
		}

		out.Filters[k] = v
	}

	if who.TenantAdmin {
		out.Branches = nil
	} else {
		if len(who.BranchIDs) == 0 {
			return Checked{}, fmt.Errorf("%w: caller has no assigned branches", ErrOutOfScope)
		}
		out.Branches = make([]string, 0, len(who.BranchIDs))
		for b, allowed := range who.BranchIDs {
			if allowed && strings.TrimSpace(b) != "" {
				out.Branches = append(out.Branches, b)
			}
		}
		sort.Strings(out.Branches)
		if len(out.Branches) == 0 {
			return Checked{}, fmt.Errorf("%w: caller has no valid branch scope", ErrOutOfScope)
		}
	}

	if len(who.ClassScope) > 0 {
		out.Classes = make([]string, 0, len(who.ClassScope))
		for c, allowed := range who.ClassScope {
			if allowed && strings.TrimSpace(c) != "" {
				out.Classes = append(out.Classes, c)
			}
		}
		sort.Strings(out.Classes)
	}

	return out, nil
}

// Action kinds the agent can only prepare, never execute.
var forbidden = map[string]bool{
	"post_receipt":      true,
	"reverse_receipt":   true,
	"change_mark":       true,
	"change_role":       true,
	"delete_record":     true,
	"change_attendance": true,
	"release_payroll":   true,
	"owner_draw":        true,
}

type Action struct {
	Kind       string
	Targets    int
	ApprovedBy string
}

// MayExecute decides whether the server may run a prepared action. Forbidden kinds never run from the agent path.
func MayExecute(a Action, who Principal) error {
	kind := strings.ToLower(strings.TrimSpace(a.Kind))
	if forbidden[kind] {
		return fmt.Errorf("%w: %s", ErrForbiddenAction, a.Kind)
	}
	if a.Targets <= 0 {
		return fmt.Errorf("%w: got %d", ErrInvalidTarget, a.Targets)
	}
	approver := strings.TrimSpace(a.ApprovedBy)
	if approver == "" || strings.TrimSpace(who.UserID) == "" || approver != who.UserID {
		return ErrNeedsApproval
	}
	return nil
}
