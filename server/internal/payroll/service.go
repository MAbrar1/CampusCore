package payroll

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

// Store persists the branch payroll document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies payroll, statutory and approval rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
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

func (s *Service) mutate(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return "", "", err
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

func replay(state *State, op, kind, hash string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, actor, action, reason, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{Action: action, Actor: actor, At: at, Reason: reason, Detail: detail})
}

func nonNilComponents(items []PayComponent) []PayComponent {
	if items == nil {
		return []PayComponent{}
	}
	return append([]PayComponent{}, items...)
}

func periodLocked(state State, period string) bool {
	for _, locked := range state.LockedPeriods {
		if locked == period {
			return true
		}
	}
	return false
}

func historyLocked(state State, effectiveFrom string) bool {
	for _, locked := range state.LockedPeriods {
		if effectiveFrom <= locked {
			return true
		}
	}
	return false
}

func findProfile(profiles []SalaryProfile, id string) *SalaryProfile {
	for i := range profiles {
		if profiles[i].ID == id {
			return &profiles[i]
		}
	}
	return nil
}

func findRules(rules []StatutoryRules, version string) *StatutoryRules {
	for i := range rules {
		if rules[i].Version == version {
			return &rules[i]
		}
	}
	return nil
}

func findRun(runs []PayrollRun, id string) *PayrollRun {
	for i := range runs {
		if runs[i].ID == id {
			return &runs[i]
		}
	}
	return nil
}

func findPayslip(run *PayrollRun, staffID string) *Payslip {
	for i := range run.Lines {
		if run.Lines[i].StaffID == staffID {
			return &run.Lines[i]
		}
	}
	return nil
}

func replayPayslip(state *State, record OperationRecord) (Payslip, bool) {
	runID, staffID, ok := strings.Cut(record.ResultID, "|")
	if !ok {
		return Payslip{}, false
	}
	run := findRun(state.Runs, runID)
	if run == nil {
		return Payslip{}, false
	}
	line := findPayslip(run, staffID)
	if line == nil {
		return Payslip{}, false
	}
	return *line, true
}

// Overview returns the branch payroll setup, runs, payslip access and audit count.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	return Overview{
		Profiles:      append([]SalaryProfile{}, state.Profiles...),
		Rules:         append([]StatutoryRules{}, state.Rules...),
		Runs:          append([]PayrollRun{}, state.Runs...),
		Accesses:      append([]PayslipAccess{}, state.Accesses...),
		Events:        append([]PayslipEvent{}, state.Events...),
		LockedPeriods: append([]string{}, state.LockedPeriods...),
		AuditCount:    len(state.Audit),
	}, nil
}

// SetSalary appends one effective-dated salary profile version. Earlier
// profiles stay unchanged as history.
func (s *Service) SetSalary(ctx context.Context, tenantID, branchID, actorID string, in SalaryInput) (SalaryProfile, error) {
	if err := s.requireStore(); err != nil {
		return SalaryProfile{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return SalaryProfile{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SalaryProfile{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SalaryProfile{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.EffectiveFrom = strings.TrimSpace(in.EffectiveFrom)
	if in.StaffID == "" || len(in.StaffID) > 100 {
		return SalaryProfile{}, fmt.Errorf("%w: staffId is required", ErrInvalid)
	}
	if !validPeriod(in.EffectiveFrom) {
		return SalaryProfile{}, fmt.Errorf("%w: effectiveFrom must be YYYY-MM", ErrInvalid)
	}
	for _, amount := range []struct {
		label string
		value int64
	}{{"basicPaisa", in.BasicPaisa}, {"advancePaisa", in.AdvancePaisa}, {"arrearsPaisa", in.ArrearsPaisa}, {"vacationPayPaisa", in.VacationPayPaisa}} {
		if err := validMoney(amount.label, amount.value); err != nil {
			return SalaryProfile{}, err
		}
	}
	if in.WorkingDays == 0 {
		in.WorkingDays = DefaultWorkingDays
	}
	if in.WorkingDays < 1 || in.WorkingDays > 31 || in.PaidDays < 0 || in.PaidDays > in.WorkingDays {
		return SalaryProfile{}, fmt.Errorf("%w: paid days must be between 0 and working days (1..31)", ErrInvalid)
	}
	if err := validComponents("allowances", in.Allowances); err != nil {
		return SalaryProfile{}, err
	}
	if err := validComponents("deductions", in.Deductions); err != nil {
		return SalaryProfile{}, err
	}
	hash := hashOf(in)
	var out SalaryProfile
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "salary_set", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if existing := findProfile(state.Profiles, record.ResultID); existing != nil {
				out = *existing
				return false, nil
			}
			return false, ErrNotFound
		}
		if historyLocked(*state, in.EffectiveFrom) {
			refused = &RuleError{Code: "period_locked", Message: "A locked payroll period cannot receive a new salary profile."}
			return false, nil
		}
		out = SalaryProfile{
			ID: newID(), StaffID: in.StaffID, EffectiveFrom: in.EffectiveFrom,
			BasicPaisa: in.BasicPaisa,
			Allowances: nonNilComponents(in.Allowances), Deductions: nonNilComponents(in.Deductions),
			AdvancePaisa: in.AdvancePaisa, ArrearsPaisa: in.ArrearsPaisa, VacationPayPaisa: in.VacationPayPaisa,
			PaidDays: in.PaidDays, WorkingDays: in.WorkingDays,
			CreatedBy: actor, CreatedAt: now,
		}
		state.Profiles = append(state.Profiles, out)
		remember(state, op, "salary_set", hash, out.ID)
		addAudit(state, actor, "payroll.salary_set", "", "profile="+out.ID+" staff="+out.StaffID+" effective="+out.EffectiveFrom, now)
		return true, nil
	})
	if err != nil {
		return SalaryProfile{}, err
	}
	if refused != nil {
		return SalaryProfile{}, refused
	}
	return out, nil
}

// SetRules appends one effective-dated statutory and tax rule version.
func (s *Service) SetRules(ctx context.Context, tenantID, branchID, actorID string, in RulesInput) (StatutoryRules, error) {
	if err := s.requireStore(); err != nil {
		return StatutoryRules{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return StatutoryRules{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return StatutoryRules{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return StatutoryRules{}, err
	}
	in.Version = strings.TrimSpace(in.Version)
	in.EffectiveFrom = strings.TrimSpace(in.EffectiveFrom)
	if in.Version == "" || len(in.Version) > 60 {
		return StatutoryRules{}, fmt.Errorf("%w: version is required", ErrInvalid)
	}
	if !validPeriod(in.EffectiveFrom) {
		return StatutoryRules{}, fmt.Errorf("%w: effectiveFrom must be YYYY-MM", ErrInvalid)
	}
	for _, amount := range []struct {
		label string
		value int64
	}{{"eobiEmployeePaisa", in.EobiEmployeePaisa}, {"eobiEmployerPaisa", in.EobiEmployerPaisa}, {"sessiEmployeePaisa", in.SessiEmployeePaisa}, {"sessiEmployerPaisa", in.SessiEmployerPaisa}} {
		if err := validMoney(amount.label, amount.value); err != nil {
			return StatutoryRules{}, err
		}
	}
	if err := validSlabs(in.TaxSlabs); err != nil {
		return StatutoryRules{}, err
	}
	hash := hashOf(in)
	var out StatutoryRules
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "rules_set", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if existing := findRules(state.Rules, record.ResultID); existing != nil {
				out = *existing
				return false, nil
			}
			return false, ErrNotFound
		}
		if historyLocked(*state, in.EffectiveFrom) {
			refused = &RuleError{Code: "period_locked", Message: "A locked payroll period cannot receive a new rules version."}
			return false, nil
		}
		if findRules(state.Rules, in.Version) != nil {
			refused = &RuleError{Code: "rules_version_exists", Message: "This statutory rules version already exists."}
			return false, nil
		}
		out = StatutoryRules{
			Version: in.Version, EffectiveFrom: in.EffectiveFrom,
			EobiEmployeePaisa: in.EobiEmployeePaisa, EobiEmployerPaisa: in.EobiEmployerPaisa,
			SessiEmployeePaisa: in.SessiEmployeePaisa, SessiEmployerPaisa: in.SessiEmployerPaisa,
			TaxSlabs: append([]TaxSlab{}, in.TaxSlabs...),
			CreatedBy: actor, CreatedAt: now,
		}
		if out.TaxSlabs == nil {
			out.TaxSlabs = []TaxSlab{}
		}
		state.Rules = append(state.Rules, out)
		remember(state, op, "rules_set", hash, out.Version)
		addAudit(state, actor, "payroll.rules_set", "", "rules="+out.Version+" effective="+out.EffectiveFrom, now)
		return true, nil
	})
	if err != nil {
		return StatutoryRules{}, err
	}
	if refused != nil {
		return StatutoryRules{}, refused
	}
	return out, nil
}

func latestRules(rules []StatutoryRules, period string) StatutoryRules {
	var best StatutoryRules
	found := false
	for _, item := range rules {
		if item.EffectiveFrom > period {
			continue
		}
		if !found || item.EffectiveFrom >= best.EffectiveFrom {
			best = item
			found = true
		}
	}
	if best.TaxSlabs == nil {
		best.TaxSlabs = []TaxSlab{}
	}
	return best
}

func taxFor(taxable int64, slabs []TaxSlab) ([]TaxLine, int64) {
	lines := []TaxLine{}
	var total int64
	for _, slab := range slabs {
		if taxable <= slab.FromPaisa {
			continue
		}
		upper := taxable
		if slab.ToPaisa > 0 && slab.ToPaisa < upper {
			upper = slab.ToPaisa
		}
		portion := upper - slab.FromPaisa
		if portion <= 0 {
			continue
		}
		tax := roundDiv(portion*slab.RateBps, 10000)
		total += tax
		to := "no limit"
		if slab.ToPaisa > 0 {
			to = fmt.Sprint(slab.ToPaisa)
		}
		lines = append(lines, TaxLine{
			FromPaisa: slab.FromPaisa, ToPaisa: slab.ToPaisa, RateBps: slab.RateBps,
			TaxablePaisa: portion, TaxPaisa: tax,
			Explanation: fmt.Sprintf(
				"%d paisa between %d and %s paisa at %.2f%% gives %d paisa tax",
				portion, slab.FromPaisa, to, float64(slab.RateBps)/100, tax,
			),
		})
	}
	return lines, total
}

func computePayslip(period string, profile SalaryProfile, rules StatutoryRules) Payslip {
	working := profile.WorkingDays
	if working <= 0 {
		working = DefaultWorkingDays
	}
	basicEarned := roundDiv(profile.BasicPaisa*int64(profile.PaidDays), int64(working))
	allowances := nonNilComponents(profile.Allowances)
	deductions := nonNilComponents(profile.Deductions)
	var allowanceTotal, deductionTotal int64
	for _, item := range allowances {
		allowanceTotal += item.AmountPaisa
	}
	for _, item := range deductions {
		deductionTotal += item.AmountPaisa
	}
	gross := basicEarned + allowanceTotal + profile.ArrearsPaisa + profile.VacationPayPaisa
	eobi := rules.EobiEmployeePaisa
	sessi := rules.SessiEmployeePaisa
	taxable := gross - eobi - sessi
	if taxable < 0 {
		taxable = 0
	}
	taxLines, tax := taxFor(taxable, rules.TaxSlabs)
	totalDeductions := deductionTotal + profile.AdvancePaisa + eobi + sessi + tax
	return Payslip{
		StaffID: profile.StaffID, Period: period,
		BasicPaisa: basicEarned, PaidDays: profile.PaidDays, WorkingDays: working,
		Allowances: allowances, Deductions: deductions,
		AdvancePaisa: profile.AdvancePaisa, ArrearsPaisa: profile.ArrearsPaisa,
		VacationPayPaisa: profile.VacationPayPaisa,
		EobiEmployeePaisa: eobi, SessiEmployeePaisa: sessi, TaxPaisa: tax,
		GrossPaisa: gross, TotalDeductionsPaisa: totalDeductions, NetPaisa: gross - totalDeductions,
		EmployerEobiPaisa: rules.EobiEmployerPaisa, EmployerSessiPaisa: rules.SessiEmployerPaisa,
		Status: PayslipPending, Confirmed: false, TaxLines: taxLines,
	}
}

func computeRun(period string, state State, actor string, now time.Time, whatIf *WhatIfInput, preview bool) (PayrollRun, error) {
	profiles := map[string]SalaryProfile{}
	for _, profile := range state.Profiles {
		if profile.EffectiveFrom > period {
			continue
		}
		existing, ok := profiles[profile.StaffID]
		if !ok || profile.EffectiveFrom >= existing.EffectiveFrom {
			profiles[profile.StaffID] = profile
		}
	}
	rules := latestRules(state.Rules, period)
	if whatIf != nil {
		for _, increment := range whatIf.Increments {
			staffID := strings.TrimSpace(increment.StaffID)
			profile, ok := profiles[staffID]
			if !ok {
				return PayrollRun{}, &RuleError{Code: "unknown_staff", Message: "A what-if increment names a staff member with no effective salary profile."}
			}
			if err := validMoney("what-if increment", increment.DeltaBasicPaisa); err != nil {
				return PayrollRun{}, err
			}
			if profile.BasicPaisa+increment.DeltaBasicPaisa > maxMoneyPaisa {
				return PayrollRun{}, fmt.Errorf("%w: what-if basic pay is too large", ErrInvalid)
			}
			profile.BasicPaisa += increment.DeltaBasicPaisa
			profiles[staffID] = profile
		}
		for _, hire := range whatIf.Hires {
			staffID := strings.TrimSpace(hire.StaffID)
			if staffID == "" || len(staffID) > 100 {
				return PayrollRun{}, fmt.Errorf("%w: a what-if hire needs a staffId", ErrInvalid)
			}
			if _, ok := profiles[staffID]; ok {
				return PayrollRun{}, &RuleError{Code: "staff_exists", Message: "A what-if hire already has an effective salary profile."}
			}
			if err := validMoney("what-if hire basicPaisa", hire.BasicPaisa); err != nil {
				return PayrollRun{}, err
			}
			if hire.WorkingDays < 1 || hire.WorkingDays > 31 || hire.PaidDays < 0 || hire.PaidDays > hire.WorkingDays {
				return PayrollRun{}, fmt.Errorf("%w: what-if hire salary fields are invalid", ErrInvalid)
			}
			if err := validComponents("allowances", hire.Allowances); err != nil {
				return PayrollRun{}, err
			}
			if err := validComponents("deductions", hire.Deductions); err != nil {
				return PayrollRun{}, err
			}
			profiles[staffID] = SalaryProfile{
				StaffID: staffID, BasicPaisa: hire.BasicPaisa,
				Allowances: nonNilComponents(hire.Allowances), Deductions: nonNilComponents(hire.Deductions),
				PaidDays: hire.PaidDays, WorkingDays: hire.WorkingDays,
			}
		}
		if len(whatIf.TaxSlabs) > 0 {
			if err := validSlabs(whatIf.TaxSlabs); err != nil {
				return PayrollRun{}, err
			}
			rules.TaxSlabs = append([]TaxSlab{}, whatIf.TaxSlabs...)
		}
	}
	if len(profiles) == 0 {
		return PayrollRun{}, &RuleError{Code: "no_salaries", Message: "Add at least one salary profile for this period before running payroll."}
	}
	ids := make([]string, 0, len(profiles))
	for id := range profiles {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	lines := make([]Payslip, 0, len(ids))
	var grossTotal, deductionsTotal, netTotal, employerCost int64
	for _, id := range ids {
		line := computePayslip(period, profiles[id], rules)
		lines = append(lines, line)
		grossTotal += line.GrossPaisa
		deductionsTotal += line.TotalDeductionsPaisa
		netTotal += line.NetPaisa
		employerCost += line.EmployerEobiPaisa + line.EmployerSessiPaisa
	}
	status := RunDraft
	if preview {
		status = RunPreview
	}
	return PayrollRun{
		ID: "", Period: period, Status: status,
		PreparedBy: actor, PreparedAt: now,
		RuleVersion: rules.Version,
		Lines: lines, GrossTotal: grossTotal, DeductionsTotal: deductionsTotal,
		NetTotal: netTotal, EmployerCostTotal: employerCost,
	}, nil
}

// RunPayroll creates an append-only payroll run for a period. A dry run returns
// a preview without saving; running an already-run period again returns the
// stored run with identical amounts. What-if adjustments only affect a preview.
func (s *Service) RunPayroll(ctx context.Context, tenantID, branchID, actorID string, in RunInput) (PayrollRun, error) {
	if err := s.requireStore(); err != nil {
		return PayrollRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PayrollRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PayrollRun{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PayrollRun{}, err
	}
	in.Period = strings.TrimSpace(in.Period)
	in.Note = strings.TrimSpace(in.Note)
	if !validPeriod(in.Period) {
		return PayrollRun{}, fmt.Errorf("%w: period must be YYYY-MM", ErrInvalid)
	}
	if len(in.Note) > 300 {
		return PayrollRun{}, fmt.Errorf("%w: note is too long", ErrInvalid)
	}
	if in.DryRun {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return PayrollRun{}, err
		}
		ensureState(&state)
		return computeRun(in.Period, state, actor, s.now(), in.WhatIf, true)
	}
	hash := hashOf(in)
	var out PayrollRun
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "run_create", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if run := findRun(state.Runs, record.ResultID); run != nil {
				out = *run
				return false, nil
			}
			return false, ErrNotFound
		}
		for i := range state.Runs {
			run := &state.Runs[i]
			if run.Period == in.Period && run.Status != RunRejected {
				remember(state, op, "run_create", hash, run.ID)
				out = *run
				return true, nil
			}
		}
		if periodLocked(*state, in.Period) {
			refused = &RuleError{Code: "period_locked", Message: "This payroll period is locked."}
			return false, nil
		}
		run, err := computeRun(in.Period, *state, actor, now, in.WhatIf, false)
		if err != nil {
			return false, err
		}
		run.ID = newID()
		run.Status = RunDraft
		run.Note = in.Note
		state.Runs = append(state.Runs, run)
		remember(state, op, "run_create", hash, run.ID)
		addAudit(state, actor, "payroll.run_created", "", "run="+run.ID+" period="+run.Period, now)
		out = run
		return true, nil
	})
	if err != nil {
		return PayrollRun{}, err
	}
	if refused != nil {
		return PayrollRun{}, refused
	}
	return out, nil
}

// ApproveRun records a second person's approval or rejection with a second factor.
// The preparer cannot approve their own run.
func (s *Service) ApproveRun(ctx context.Context, tenantID, branchID, actorID, runID string, in ApprovalInput) (PayrollRun, error) {
	if err := s.requireStore(); err != nil {
		return PayrollRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PayrollRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PayrollRun{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PayrollRun{}, err
	}
	runID = strings.TrimSpace(runID)
	if runID == "" {
		return PayrollRun{}, fmt.Errorf("%w: runId is required", ErrInvalid)
	}
	decision := strings.ToLower(strings.TrimSpace(in.Decision))
	if decision != "approve" && decision != "reject" {
		return PayrollRun{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	secondFactor := strings.TrimSpace(in.SecondFactor)
	if len(secondFactor) < minSecondFactorLen {
		return PayrollRun{}, fmt.Errorf("%w: secondFactor must be at least %d characters", ErrInvalid, minSecondFactorLen)
	}
	reason := strings.TrimSpace(in.Reason)
	if len(reason) > 500 {
		return PayrollRun{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(struct {
		ID, Decision, SecondFactor, Reason string
	}{runID, decision, secondFactor, reason})
	var out PayrollRun
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "run_approve", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if run := findRun(state.Runs, record.ResultID); run != nil {
				out = *run
				return false, nil
			}
			return false, ErrNotFound
		}
		run := findRun(state.Runs, runID)
		if run == nil {
			return false, ErrNotFound
		}
		if run.Status != RunDraft {
			refused = &RuleError{Code: "run_status", Message: "Only a draft payroll run can be approved or rejected."}
			return false, nil
		}
		if actor == run.PreparedBy {
			refused = &RuleError{Code: "approver_is_preparer", Message: "The person who prepared the run cannot approve it."}
			return false, nil
		}
		nowUTC := now
		run.ApprovedBy = actor
		run.ApprovedAt = &nowUTC
		action := "payroll.run_approved"
		if decision == "approve" {
			run.Status = RunApproved
		} else {
			run.Status = RunRejected
			action = "payroll.run_rejected"
		}
		remember(state, op, "run_approve", hash, run.ID)
		addAudit(state, actor, action, reason, "run="+run.ID+" period="+run.Period, now)
		out = *run
		return true, nil
	})
	if err != nil {
		return PayrollRun{}, err
	}
	if refused != nil {
		return PayrollRun{}, refused
	}
	return out, nil
}

// ReleaseRun releases an approved run, locks the month and records a cash-payout
// acknowledgement when the payout is in cash. The preparer cannot release.
func (s *Service) ReleaseRun(ctx context.Context, tenantID, branchID, actorID, runID string, in ReleaseInput) (PayrollRun, error) {
	if err := s.requireStore(); err != nil {
		return PayrollRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PayrollRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PayrollRun{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PayrollRun{}, err
	}
	runID = strings.TrimSpace(runID)
	if runID == "" {
		return PayrollRun{}, fmt.Errorf("%w: runId is required", ErrInvalid)
	}
	ack := strings.TrimSpace(in.PayoutAck)
	reason := strings.TrimSpace(in.Reason)
	if len(reason) > 500 {
		return PayrollRun{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(struct {
		ID         string
		CashPayout bool
		PayoutAck  string
		Reason     string
	}{runID, in.CashPayout, ack, reason})
	var out PayrollRun
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "run_release", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if run := findRun(state.Runs, record.ResultID); run != nil {
				out = *run
				return false, nil
			}
			return false, ErrNotFound
		}
		run := findRun(state.Runs, runID)
		if run == nil {
			return false, ErrNotFound
		}
		if run.Status != RunApproved {
			refused = &RuleError{Code: "run_not_approved", Message: "Approve the payroll run before release."}
			return false, nil
		}
		if actor == run.PreparedBy {
			refused = &RuleError{Code: "releaser_is_preparer", Message: "The person who prepared the run cannot release it."}
			return false, nil
		}
		if in.CashPayout && len(ack) < 4 {
			refused = &RuleError{Code: "payout_ack_required", Message: "Cash payout needs an OTP or signature acknowledgement."}
			return false, nil
		}
		nowUTC := now
		run.Status = RunReleased
		run.ReleasedBy = actor
		run.ReleasedAt = &nowUTC
		run.CashPayout = in.CashPayout
		run.PayoutAcknowledged = in.CashPayout
		if !periodLocked(*state, run.Period) {
			state.LockedPeriods = append(state.LockedPeriods, run.Period)
		}
		remember(state, op, "run_release", hash, run.ID)
		addAudit(state, actor, "payroll.run_released", reason, "run="+run.ID+" period="+run.Period+" cash="+fmt.Sprint(in.CashPayout), now)
		out = *run
		return true, nil
	})
	if err != nil {
		return PayrollRun{}, err
	}
	if refused != nil {
		return PayrollRun{}, refused
	}
	return out, nil
}

// SetPayslipStatus changes one payslip's monthly status (paid, pending, held or
// disputed) and appends the status history event.
func (s *Service) SetPayslipStatus(ctx context.Context, tenantID, branchID, actorID, runID, staffID string, in PayslipStatusInput) (Payslip, error) {
	if err := s.requireStore(); err != nil {
		return Payslip{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Payslip{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Payslip{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Payslip{}, err
	}
	runID, staffID = strings.TrimSpace(runID), strings.TrimSpace(staffID)
	status := strings.ToLower(strings.TrimSpace(in.Status))
	switch status {
	case PayslipPending, PayslipPaid, PayslipHeld, PayslipDisputed:
	default:
		return Payslip{}, fmt.Errorf("%w: status must be pending, paid, held or disputed", ErrInvalid)
	}
	reason := strings.TrimSpace(in.Reason)
	if len(reason) > 500 {
		return Payslip{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(struct {
		RunID, StaffID, Status, Reason string
	}{runID, staffID, status, reason})
	var out Payslip
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "payslip_status", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if existing, found := replayPayslip(state, record); found {
				out = existing
				return false, nil
			}
			return false, ErrNotFound
		}
		run := findRun(state.Runs, runID)
		if run == nil {
			return false, ErrNotFound
		}
		line := findPayslip(run, staffID)
		if line == nil {
			return false, ErrNotFound
		}
		if run.Status != RunReleased {
			refused = &RuleError{Code: "run_not_released", Message: "Payslip status is set after the payroll run is released."}
			return false, nil
		}
		if (status == PayslipHeld || status == PayslipDisputed) && reason == "" {
			refused = &RuleError{Code: "reason_required", Message: "A held or disputed payslip needs a reason."}
			return false, nil
		}
		line.Status = status
		state.Events = append(state.Events, PayslipEvent{
			ID: newID(), RunID: runID, StaffID: staffID, Action: "status", Status: status,
			Actor: actor, Reason: reason, At: now,
		})
		remember(state, op, "payslip_status", hash, runID+"|"+staffID)
		addAudit(state, actor, "payroll.payslip_status", reason, "run="+runID+" staff="+staffID+" status="+status, now)
		out = *line
		return true, nil
	})
	if err != nil {
		return Payslip{}, err
	}
	if refused != nil {
		return Payslip{}, refused
	}
	return out, nil
}

// ConfirmPayslip records the employee's confirmation of their payslip.
func (s *Service) ConfirmPayslip(ctx context.Context, tenantID, branchID, actorID, runID, staffID string, in PayslipConfirmInput) (Payslip, error) {
	if err := s.requireStore(); err != nil {
		return Payslip{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Payslip{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Payslip{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Payslip{}, err
	}
	if !in.Confirmed {
		return Payslip{}, fmt.Errorf("%w: confirmed must be true", ErrInvalid)
	}
	runID, staffID = strings.TrimSpace(runID), strings.TrimSpace(staffID)
	hash := hashOf(struct {
		RunID, StaffID string
		Confirmed      bool
	}{runID, staffID, in.Confirmed})
	var out Payslip
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "payslip_confirm", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if existing, found := replayPayslip(state, record); found {
				out = existing
				return false, nil
			}
			return false, ErrNotFound
		}
		run := findRun(state.Runs, runID)
		if run == nil {
			return false, ErrNotFound
		}
		if run.Status == RunRejected {
			refused = &RuleError{Code: "run_rejected", Message: "A rejected payroll run has no payable payslip."}
			return false, nil
		}
		line := findPayslip(run, staffID)
		if line == nil {
			return false, ErrNotFound
		}
		nowUTC := now
		line.Confirmed = true
		line.ConfirmedBy = actor
		line.ConfirmedAt = &nowUTC
		state.Events = append(state.Events, PayslipEvent{
			ID: newID(), RunID: runID, StaffID: staffID, Action: "confirm", Actor: actor, At: now,
		})
		remember(state, op, "payslip_confirm", hash, runID+"|"+staffID)
		addAudit(state, actor, "payroll.payslip_confirmed", "", "run="+runID+" staff="+staffID, now)
		out = *line
		return true, nil
	})
	if err != nil {
		return Payslip{}, err
	}
	if refused != nil {
		return Payslip{}, refused
	}
	return out, nil
}

func payslipLines(line Payslip) []PayslipLine {
	lines := []PayslipLine{
		{LabelEn: "Basic pay (paid days)", LabelUr: "بنیادی تنخواہ (حاضری دن)", AmountPaisa: line.BasicPaisa, Kind: "earning"},
	}
	for _, item := range line.Allowances {
		lines = append(lines, PayslipLine{LabelEn: item.Name, LabelUr: item.Name, AmountPaisa: item.AmountPaisa, Kind: "earning"})
	}
	if line.ArrearsPaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "Arrears", LabelUr: "بقایا", AmountPaisa: line.ArrearsPaisa, Kind: "earning"})
	}
	if line.VacationPayPaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "Vacation pay", LabelUr: "چھٹی کی تنخواہ", AmountPaisa: line.VacationPayPaisa, Kind: "earning"})
	}
	lines = append(lines, PayslipLine{LabelEn: "Gross pay", LabelUr: "کل تنخواہ", AmountPaisa: line.GrossPaisa, Kind: "total"})
	if line.EobiEmployeePaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "EOBI (employee)", LabelUr: "ای او بی آئی (ملازم)", AmountPaisa: line.EobiEmployeePaisa, Kind: "deduction"})
	}
	if line.SessiEmployeePaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "Social security (employee)", LabelUr: "سوشل سیکورٹی (ملازم)", AmountPaisa: line.SessiEmployeePaisa, Kind: "deduction"})
	}
	if line.TaxPaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "Income tax", LabelUr: "انکم ٹیکس", AmountPaisa: line.TaxPaisa, Kind: "deduction"})
	}
	if line.AdvancePaisa > 0 {
		lines = append(lines, PayslipLine{LabelEn: "Advance recovery", LabelUr: "ایڈوانس واپسی", AmountPaisa: line.AdvancePaisa, Kind: "deduction"})
	}
	for _, item := range line.Deductions {
		lines = append(lines, PayslipLine{LabelEn: item.Name, LabelUr: item.Name, AmountPaisa: item.AmountPaisa, Kind: "deduction"})
	}
	lines = append(lines,
		PayslipLine{LabelEn: "Total deductions", LabelUr: "کل کٹوتی", AmountPaisa: line.TotalDeductionsPaisa, Kind: "total"},
		PayslipLine{LabelEn: "Net pay", LabelUr: "خالص تنخواہ", AmountPaisa: line.NetPaisa, Kind: "total"},
	)
	return lines
}

// OpenPayslip returns a watermarked English or Urdu payslip document and appends
// a logged access record.
func (s *Service) OpenPayslip(ctx context.Context, tenantID, branchID, actorID, runID, staffID string, in PayslipOpenInput) (PayslipDocument, error) {
	if err := s.requireStore(); err != nil {
		return PayslipDocument{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PayslipDocument{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PayslipDocument{}, err
	}
	runID, staffID = strings.TrimSpace(runID), strings.TrimSpace(staffID)
	language := strings.ToLower(strings.TrimSpace(in.Language))
	if language == "" {
		language = "en"
	}
	if language != "en" && language != "ur" {
		return PayslipDocument{}, fmt.Errorf("%w: language must be en or ur", ErrInvalid)
	}
	var out PayslipDocument
	var refused error
	_, err = s.mutate(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		run := findRun(state.Runs, runID)
		if run == nil {
			return false, ErrNotFound
		}
		line := findPayslip(run, staffID)
		if line == nil {
			return false, ErrNotFound
		}
		if run.Status == RunRejected {
			refused = &RuleError{Code: "run_rejected", Message: "A rejected payroll run has no payable payslip."}
			return false, nil
		}
		accessID := newID()
		watermark := fmt.Sprintf("CONFIDENTIAL PAYSLIP · %s · %s · %s", run.Period, staffID, accessID)
		out = PayslipDocument{
			Payslip: *line, Language: language, Watermark: watermark, AccessID: accessID,
			OpenedAt: now, Lines: payslipLines(*line),
		}
		state.Accesses = append(state.Accesses, PayslipAccess{
			ID: accessID, RunID: run.ID, StaffID: staffID, Period: run.Period,
			ViewedBy: actor, ViewedAt: now, Watermark: watermark,
		})
		addAudit(state, actor, "payroll.payslip_opened", "", "run="+runID+" staff="+staffID+" lang="+language, now)
		return true, nil
	})
	if err != nil {
		return PayslipDocument{}, err
	}
	if refused != nil {
		return PayslipDocument{}, refused
	}
	return out, nil
}

// Advisory explains EOBI, social security and withholding for a taxable amount
// using the rules effective for the period.
func (s *Service) Advisory(ctx context.Context, tenantID, branchID, period string, taxablePaisa int64) (Advisory, error) {
	if err := s.requireStore(); err != nil {
		return Advisory{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Advisory{}, err
	}
	period = strings.TrimSpace(period)
	if !validPeriod(period) {
		return Advisory{}, fmt.Errorf("%w: period must be YYYY-MM", ErrInvalid)
	}
	if taxablePaisa < 0 {
		return Advisory{}, fmt.Errorf("%w: taxablePaisa cannot be negative", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Advisory{}, err
	}
	ensureState(&state)
	rules := latestRules(state.Rules, period)
	lines, tax := taxFor(taxablePaisa, rules.TaxSlabs)
	explanation := fmt.Sprintf("Period %s has no statutory rules configured; tax is 0 paisa.", period)
	if rules.Version != "" {
		explanation = fmt.Sprintf(
			"Period %s uses rules %s effective %s: employee EOBI %d paisa, social security %d paisa, tax %d paisa on taxable %d paisa.",
			period, rules.Version, rules.EffectiveFrom, rules.EobiEmployeePaisa, rules.SessiEmployeePaisa, tax, taxablePaisa,
		)
	}
	return Advisory{
		Period: period, RuleVersion: rules.Version, EffectiveFrom: rules.EffectiveFrom,
		EobiEmployeePaisa: rules.EobiEmployeePaisa, SessiEmployeePaisa: rules.SessiEmployeePaisa,
		TaxablePaisa: taxablePaisa, TaxPaisa: tax, TaxLines: lines, Explanation: explanation,
	}, nil
}
