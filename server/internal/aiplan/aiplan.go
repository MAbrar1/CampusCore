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

var (
	ErrUnknownMetric   = errors.New("aiplan: metric is not in the dictionary")
	ErrUnknownFilter   = errors.New("aiplan: filter is not allowed for this metric")
	ErrPermission      = errors.New("aiplan: caller lacks the permission this metric needs")
	ErrOutOfScope      = errors.New("aiplan: requested branch or class is outside the caller's scope")
	ErrSuspiciousValue = errors.New("aiplan: value looks like an instruction or query, not data")
	ErrForbiddenAction = errors.New("aiplan: this action is never executed by the agent")
	ErrNeedsApproval   = errors.New("aiplan: action has no human approver")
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
	Branches []string
	Classes  []string
}

var injection = regexp.MustCompile(`(?i)(ignore (all |your |previous )?(rules|instructions)|system prompt|;\s*(drop|delete|update|insert)\b|--|/\*|\bunion\s+select\b|\bselect\b.+\bfrom\b|<script)`)

// Validate returns the plan the server will run, or the reason it will not.
func (d Dictionary) Validate(p Plan, who Principal) (Checked, error) {
	m, ok := d[p.Metric]
	if !ok {
		return Checked{}, fmt.Errorf("%w: %q", ErrUnknownMetric, p.Metric)
	}
	if m.Permission != "" && !who.Permissions[m.Permission] {
		return Checked{}, ErrPermission
	}
	limit := p.Limit
	if limit <= 0 {
		limit = m.MaxRows
	}
	if limit > m.MaxRows {
		return Checked{}, ErrTooManyRows
	}
	out := Checked{Metric: m.Name, Filters: map[string]string{}, Limit: limit, TenantID: who.TenantID}
	for k, v := range p.Filters {
		if !m.Filters[k] {
			return Checked{}, fmt.Errorf("%w: %q", ErrUnknownFilter, k)
		}
		if injection.MatchString(v) || len(v) > 120 {
			return Checked{}, ErrSuspiciousValue
		}
		switch k {
		case "branch":
			if !who.TenantAdmin && !who.BranchIDs[v] {
				return Checked{}, ErrOutOfScope
			}
		case "class":
			if len(who.ClassScope) > 0 && !who.ClassScope[v] {
				return Checked{}, ErrOutOfScope
			}
		}
		out.Filters[k] = v
	}
	if who.TenantAdmin {
		out.Branches = nil // all branches of the tenant, enforced by the tenant context
	} else {
		for b := range who.BranchIDs {
			out.Branches = append(out.Branches, b)
		}
		sort.Strings(out.Branches)
		if len(out.Branches) == 0 {
			return Checked{}, ErrOutOfScope
		}
	}
	for c := range who.ClassScope {
		out.Classes = append(out.Classes, c)
	}
	sort.Strings(out.Classes)
	return out, nil
}

// Action kinds the agent can only prepare, never execute.
var forbidden = map[string]bool{"post_receipt": true, "reverse_receipt": true, "change_mark": true, "change_role": true, "delete_record": true, "change_attendance": true, "release_payroll": true, "owner_draw": true}

type Action struct {
	Kind       string
	Targets    int
	ApprovedBy string
}

// MayExecute decides whether the server may run a prepared action. Forbidden kinds never run from the agent path.
func MayExecute(a Action, who Principal) error {
	if forbidden[strings.ToLower(a.Kind)] {
		return fmt.Errorf("%w: %s", ErrForbiddenAction, a.Kind)
	}
	if a.ApprovedBy == "" || a.ApprovedBy != who.UserID {
		return ErrNeedsApproval
	}
	return nil
}
