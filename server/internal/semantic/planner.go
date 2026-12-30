package semantic

import (
	"context"
	"fmt"

	"campuscore/server/internal/aiplan"
)

// Scope is the server-injected tenant and branch limit for one query. It never
// comes from the model or the plan.
type Scope struct {
	TenantID    string
	Branches    []string
	TenantAdmin bool
}

// Executor runs one validated read-only query with the server scope applied.
type Executor interface {
	Query(ctx context.Context, scope Scope, query string, args ...any) (columns []string, rows [][]any, err error)
}

// Query is a validated, parameterised read-only plan. It can be shown to the
// caller and replayed; it contains no personal data.
type Query struct {
	Metric  string            `json:"metric"`
	Filters map[string]string `json:"filters"`
	Limit   int               `json:"limit"`
	Sources []string          `json:"sources"`
	SQL     string            `json:"sql"`
	Args    []any             `json:"-"`
	Scope   Scope             `json:"-"`
}

// Result is the rows returned for one approved metric.
type Result struct {
	Metric   string            `json:"metric"`
	Filters  map[string]string `json:"filters"`
	Limit    int               `json:"limit"`
	Sources  []string          `json:"sources"`
	Columns  []string          `json:"columns"`
	Rows     [][]any           `json:"rows"`
	RowCount int               `json:"rowCount"`
}

// Planner validates a model plan and runs it as a read-only query. An empty
// Dictionary uses DefaultDictionary.
type Planner struct {
	Executor   Executor
	Dictionary Dictionary
}

func (p *Planner) dictionary() Dictionary {
	if p != nil && len(p.Dictionary) > 0 {
		return p.Dictionary
	}
	return DefaultDictionary()
}

// Prepare validates a plan with aiplan.Validate and builds the parameterised
// query. Tenant, branch and class scope come from the caller's principal.
func (p *Planner) Prepare(plan aiplan.Plan, who aiplan.Principal) (Query, error) {
	dict := p.dictionary()
	checked, err := dict.planDictionary().Validate(plan, who)
	if err != nil {
		return Query{}, err
	}
	metric, ok := dict[checked.Metric]
	if !ok {
		return Query{}, fmt.Errorf("%w: %q", aiplan.ErrUnknownMetric, checked.Metric)
	}
	sqlText, args, err := metric.query(checked)
	if err != nil {
		return Query{}, err
	}
	filters := make(map[string]string, len(checked.Filters))
	for key, value := range checked.Filters {
		filters[key] = value
	}
	return Query{
		Metric:  checked.Metric,
		Filters: filters,
		Limit:   checked.Limit,
		Sources: append([]string(nil), metric.Sources...),
		SQL:     sqlText,
		Args:    args,
		Scope: Scope{
			TenantID:    checked.TenantID,
			Branches:    append([]string(nil), checked.Branches...),
			TenantAdmin: who.TenantAdmin,
		},
	}, nil
}

// Run validates, builds and executes the plan in one read-only transaction.
// The row cap is applied by the SQL LIMIT and checked again on the result.
func (p *Planner) Run(ctx context.Context, plan aiplan.Plan, who aiplan.Principal) (Result, error) {
	query, err := p.Prepare(plan, who)
	if err != nil {
		return Result{}, err
	}
	if p == nil || p.Executor == nil {
		return Result{}, ErrNoDatabase
	}
	columns, rows, err := p.Executor.Query(ctx, query.Scope, query.SQL, query.Args...)
	if err != nil {
		return Result{}, err
	}
	if len(rows) > query.Limit {
		rows = rows[:query.Limit]
	}
	return Result{
		Metric:   query.Metric,
		Filters:  query.Filters,
		Limit:    query.Limit,
		Sources:  query.Sources,
		Columns:  append([]string(nil), columns...),
		Rows:     rows,
		RowCount: len(rows),
	}, nil
}
