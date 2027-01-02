// Package multibranch implements FAM-20 (MB-01, MB-03, MB-05, MB-07):
// group dashboard and branch comparison with stale branches excluded from live
// totals; student transfers between branches with paired ledger entries, two
// approvals, moved history and a reversal window; an inter-branch ledger with
// paired entries, netted balances and consolidated books with eliminations;
// and group fee structures with controlled branch overrides and effective
// dates.
//
// The group document is tenant-scoped: it spans the tenant's branches, so RLS
// isolates tenants and the API checks the multibranch permissions and each
// branch id on every command. Money is integer minor units. Every state change
// appends an audit event and is idempotent by operation id.
package multibranch

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	ActionRead    = "multibranch.read"
	ActionWrite   = "multibranch.write"
	ActionApprove = "multibranch.approve"

	TransferPending  = "pending"
	TransferApproved = "approved"
	TransferReversed = "reversed"

	InterBranchPending = "pending"
	InterBranchPosted  = "posted"

	FeeDraft     = "draft"
	FeePublished = "published"

	DefaultStaleAfterHours = 72
	DefaultUndoHours       = 72

	DelegationAdminOnly = "admin_only"
	DelegationDelegable = "delegable"

	ActionPlatformDelegationRead = "platform.multibranch.read"
	ActionPlatformDelegationLock = "platform.multibranch.manage"

	RiskStale         = "stale"
	RiskLowCollection = "low_collection"
	RiskLowAttendance = "low_attendance"

	BriefStale              = "stale_branch"
	BriefLowCollection      = "low_collection"
	BriefLowAttendance      = "low_attendance"
	BriefPendingTransfer    = "pending_transfer"
	BriefPendingInterBranch = "pending_inter_branch"

	AccountReceivable  = "1200" // Fees receivable
	AccountReceivable2 = "1150" // Inter-branch receivable
	AccountPayable     = "2050" // Inter-branch payable
	AccountClearance   = "5100" // Inter-branch clearing / cost
	AccountIncome      = "4200" // Inter-branch income
)

var (
	ErrScope      = errors.New("multibranch: tenant is required")
	ErrStore      = errors.New("multibranch: store is not configured")
	ErrInvalid    = errors.New("multibranch: invalid request")
	ErrNotFound   = errors.New("multibranch: not found")
	ErrConflict   = errors.New("multibranch: state changed on another device")
	ErrOpConflict = errors.New("multibranch: operation id was used for another payload")

	uuidPattern     = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	currencyPattern = regexp.MustCompile(`^[A-Z]{3}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "multibranch rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

func validDate(value string) bool {
	if len(value) != 10 {
		return false
	}
	_, err := time.Parse("2006-01-02", value)
	return err == nil
}

func validCurrency(code string) bool { return currencyPattern.MatchString(strings.TrimSpace(code)) }

// Settings holds the stale and reversal windows in hours.
type Settings struct {
	StaleAfterHours int `json:"staleAfterHours"`
	UndoHours       int `json:"undoHours"`
}

func defaultSettings() Settings {
	return Settings{StaleAfterHours: DefaultStaleAfterHours, UndoHours: DefaultUndoHours}
}

// BranchSnapshot is the latest reported figures for one branch.
type BranchSnapshot struct {
	BranchID          string `json:"branchId"`
	BranchName        string `json:"branchName"`
	AsOfDate          string `json:"asOfDate"`
	SyncedAt          string `json:"syncedAt"`
	ActiveStudents    int    `json:"activeStudents"`
	FeeCollectedMinor int64  `json:"feeCollectedMinor"`
	FeeExpectedMinor  int64  `json:"feeExpectedMinor"`
	AttendancePresent int    `json:"attendancePresent"`
	AttendanceTotal   int    `json:"attendanceTotal"`
	CashInMinor       int64  `json:"cashInMinor"`
	ExpensesMinor     int64  `json:"expensesMinor"`
}

// BranchComparison adds the computed rates, health score, risk flags, stale
// marker and league rank to one branch's figures.
type BranchComparison struct {
	BranchID                 string   `json:"branchId"`
	BranchName               string   `json:"branchName"`
	AsOfDate                 string   `json:"asOfDate"`
	SyncedAt                 string   `json:"syncedAt"`
	ActiveStudents           int      `json:"activeStudents"`
	FeeCollectedMinor        int64    `json:"feeCollectedMinor"`
	FeeExpectedMinor         int64    `json:"feeExpectedMinor"`
	AttendancePresent        int      `json:"attendancePresent"`
	AttendanceTotal          int      `json:"attendanceTotal"`
	CashInMinor              int64    `json:"cashInMinor"`
	ExpensesMinor            int64    `json:"expensesMinor"`
	CollectionRateBps        int      `json:"collectionRateBps"`
	AttendanceRateBps        int      `json:"attendanceRateBps"`
	CollectedPerStudentMinor int64    `json:"collectedPerStudentMinor"`
	HealthScore              int      `json:"healthScore"`
	Stale                    bool     `json:"stale"`
	Rank                     int      `json:"rank"`
	Risks                    []string `json:"risks"`
}

// LiveTotals sums only the branches that are not stale.
type LiveTotals struct {
	FreshBranches            int      `json:"freshBranches"`
	StaleBranches            int      `json:"staleBranches"`
	ExcludedStale            []string `json:"excludedStale"`
	ActiveStudents           int      `json:"activeStudents"`
	FeeCollectedMinor        int64    `json:"feeCollectedMinor"`
	FeeExpectedMinor         int64    `json:"feeExpectedMinor"`
	AttendancePresent        int      `json:"attendancePresent"`
	AttendanceTotal          int      `json:"attendanceTotal"`
	CashInMinor              int64    `json:"cashInMinor"`
	ExpensesMinor            int64    `json:"expensesMinor"`
	CollectionRateBps        int      `json:"collectionRateBps"`
	AttendanceRateBps        int      `json:"attendanceRateBps"`
	CollectedPerStudentMinor int64    `json:"collectedPerStudentMinor"`
}

// BriefItem is one owner morning-brief line.
type BriefItem struct {
	Code     string `json:"code"`
	BranchID string `json:"branchId"`
	Ref      string `json:"ref"`
}

// Approval records one person's approval.
type Approval struct {
	By string `json:"by"`
	At string `json:"at"`
}

// PairLine is one balanced line posted on one branch.
type PairLine struct {
	BranchID    string `json:"branchId"`
	Account     string `json:"account"`
	DebitMinor  int64  `json:"debitMinor"`
	CreditMinor int64  `json:"creditMinor"`
}

// TransferEvent is one append-only history entry. The same entry shape is used
// for the transfer's own actions and for the student history that moves with
// the student to the receiving branch.
type TransferEvent struct {
	ID       string `json:"id"`
	Action   string `json:"action"`
	Actor    string `json:"actor"`
	BranchID string `json:"branchId"`
	Detail   string `json:"detail"`
	At       string `json:"at"`
}

// Transfer is a student transfer between two branches of one tenant.
type Transfer struct {
	ID               string          `json:"id"`
	StudentID        string          `json:"studentId"`
	StudentReference string          `json:"studentReference"`
	FromBranchID     string          `json:"fromBranchId"`
	ToBranchID       string          `json:"toBranchId"`
	BalanceMinor     int64           `json:"balanceMinor"`
	Currency         string          `json:"currency"`
	Reason           string          `json:"reason"`
	Status           string          `json:"status"`
	RequestedBy      string          `json:"requestedBy"`
	RequestedAt      string          `json:"requestedAt"`
	Approvals        []Approval      `json:"approvals"`
	ApprovedBy       string          `json:"approvedBy"`
	ApprovedAt       string          `json:"approvedAt"`
	ReversibleUntil  string          `json:"reversibleUntil"`
	PairedEntries    []PairLine      `json:"pairedEntries"`
	ReversalEntries  []PairLine      `json:"reversalEntries"`
	History          []TransferEvent `json:"history"`
	StudentHistory   []TransferEvent `json:"studentHistory"`
	ReversedBy       string          `json:"reversedBy"`
	ReversedAt       string          `json:"reversedAt"`
	ReversalReason   string          `json:"reversalReason"`
}

// InterBranchEntry is a paired inter-branch charge or cost transfer.
type InterBranchEntry struct {
	ID            string     `json:"id"`
	FromBranchID  string     `json:"fromBranchId"`
	ToBranchID    string     `json:"toBranchId"`
	AmountMinor   int64      `json:"amountMinor"`
	Currency      string     `json:"currency"`
	Description   string     `json:"description"`
	Status        string     `json:"status"`
	RequestedBy   string     `json:"requestedBy"`
	RequestedAt   string     `json:"requestedAt"`
	ApprovedBy    string     `json:"approvedBy"`
	ApprovedAt    string     `json:"approvedAt"`
	PairedEntries []PairLine `json:"pairedEntries"`
}

// FeeHead is one line in a group fee structure.
type FeeHead struct {
	Code        string `json:"code"`
	Label       string `json:"label"`
	AmountMinor int64  `json:"amountMinor"`
	Locked      bool   `json:"locked"`
}

// OverrideHead replaces one unlocked group head amount for a branch.
type OverrideHead struct {
	Code        string `json:"code"`
	AmountMinor int64  `json:"amountMinor"`
}

// BranchOverride is one controlled branch override with its effective date.
type BranchOverride struct {
	ID            string         `json:"id"`
	BranchID      string         `json:"branchId"`
	EffectiveFrom string         `json:"effectiveFrom"`
	Reason        string         `json:"reason"`
	Heads         []OverrideHead `json:"heads"`
	CreatedBy     string         `json:"createdBy"`
	CreatedAt     string         `json:"createdAt"`
}

// FeeStructure is one versioned group fee structure with branch overrides.
type FeeStructure struct {
	ID            string           `json:"id"`
	Name          string           `json:"name"`
	Currency      string           `json:"currency"`
	EffectiveFrom string           `json:"effectiveFrom"`
	Status        string           `json:"status"`
	Version       int              `json:"version"`
	Heads         []FeeHead        `json:"heads"`
	Overrides     []BranchOverride `json:"overrides"`
	CreatedBy     string           `json:"createdBy"`
	CreatedAt     string           `json:"createdAt"`
	PublishedBy   string           `json:"publishedBy"`
	PublishedAt   string           `json:"publishedAt"`
}

// EffectiveFee is the fee a branch pays on a date after overrides apply.
type EffectiveFee struct {
	StructureID string    `json:"structureId"`
	BranchID    string    `json:"branchId"`
	OnDate      string    `json:"onDate"`
	Currency    string    `json:"currency"`
	Heads       []FeeHead `json:"heads"`
}

// AuditEvent records one state change with actor, branch and reason.
type AuditEvent struct {
	ID         string `json:"id"`
	Actor      string `json:"actor"`
	Action     string `json:"action"`
	BranchID   string `json:"branchId"`
	TargetType string `json:"targetType"`
	TargetID   string `json:"targetId"`
	Reason     string `json:"reason"`
	Detail     string `json:"detail"`
	At         string `json:"at"`
}

// OperationRecord is the idempotency entry for one operation id.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	Actor    string `json:"actor,omitempty"`
	ResultID string `json:"resultId"`
}

// PairNet is the netted balance between two branches.
type PairNet struct {
	FromBranchID string `json:"fromBranchId"`
	ToBranchID   string `json:"toBranchId"`
	NetMinor     int64  `json:"netMinor"`
}

// BranchPosition is one branch's inter-branch receivable, payable and net.
type BranchPosition struct {
	BranchID        string `json:"branchId"`
	ReceivableMinor int64  `json:"receivableMinor"`
	PayableMinor    int64  `json:"payableMinor"`
	NetMinor        int64  `json:"netMinor"`
}

// ConsolidatedBooks is the netted group view with inter-branch eliminations.
type ConsolidatedBooks struct {
	Netted            []PairNet        `json:"netted"`
	Positions         []BranchPosition `json:"positions"`
	EliminationsMinor int64            `json:"eliminationsMinor"`
	NetGroupMinor     int64            `json:"netGroupMinor"`
}

// DelegationRow is one setting area in the Branch Manager delegation matrix.
// A row is either admin_only or delegable to Branch Managers. Super Admin can
// lock a row; while locked, the tenant cannot change it.
type DelegationRow struct {
	Area      string `json:"area"`
	Mode      string `json:"mode"`
	Locked    bool   `json:"locked"`
	LockedBy  string `json:"lockedBy,omitempty"`
	LockedAt  string `json:"lockedAt,omitempty"`
	UpdatedBy string `json:"updatedBy,omitempty"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

// DelegationAreas is the fixed set of setting areas in the matrix. New areas
// start as Admin-only so Branch Managers gain nothing by default.
var DelegationAreas = []string{
	"branding", "staff", "fees", "admissions", "academics",
	"attendance", "communication", "transport", "hostel", "policies",
}

func validDelegationArea(area string) bool {
	for _, known := range DelegationAreas {
		if known == area {
			return true
		}
	}
	return false
}

// State is the tenant group document.
type State struct {
	Version          int64                      `json:"version"`
	Settings         Settings                   `json:"settings"`
	Branches         []BranchSnapshot           `json:"branches"`
	Transfers        []Transfer                 `json:"transfers"`
	InterBranch      []InterBranchEntry         `json:"interBranch"`
	FeeStructures    []FeeStructure             `json:"feeStructures"`
	DelegationMatrix []DelegationRow            `json:"delegationMatrix,omitempty"`
	Audit            []AuditEvent               `json:"audit"`
	Operations       map[string]OperationRecord `json:"operations"`
}

// Overview is the group dashboard payload.
type Overview struct {
	GeneratedAt      string             `json:"generatedAt"`
	Settings         Settings           `json:"settings"`
	Branches         []BranchComparison `json:"branches"`
	LiveTotals       LiveTotals         `json:"liveTotals"`
	League           []string           `json:"league"`
	Brief            []BriefItem        `json:"brief"`
	Transfers        []Transfer         `json:"transfers"`
	InterBranch      []InterBranchEntry `json:"interBranch"`
	Consolidated     ConsolidatedBooks  `json:"consolidated"`
	FeeStructures    []FeeStructure     `json:"feeStructures"`
	DelegationMatrix []DelegationRow    `json:"delegationMatrix"`
	Audit            []AuditEvent       `json:"audit"`
	Empty            bool               `json:"empty"`
}

func ensureState(state *State) {
	if state.Settings.StaleAfterHours <= 0 {
		state.Settings.StaleAfterHours = DefaultStaleAfterHours
	}
	if state.Settings.UndoHours <= 0 {
		state.Settings.UndoHours = DefaultUndoHours
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	ensureDelegation(state)
}

// ensureDelegation keeps every known setting area in a stable order. Missing
// rows default to Admin-only and unlocked; unknown stored areas are dropped.
func ensureDelegation(state *State) {
	existing := map[string]DelegationRow{}
	for _, row := range state.DelegationMatrix {
		area := strings.TrimSpace(row.Area)
		if !validDelegationArea(area) {
			continue
		}
		row.Area = area
		if row.Mode != DelegationDelegable {
			row.Mode = DelegationAdminOnly
		}
		existing[area] = row
	}
	rows := make([]DelegationRow, 0, len(DelegationAreas))
	for _, area := range DelegationAreas {
		row, ok := existing[area]
		if !ok {
			row = DelegationRow{Area: area, Mode: DelegationAdminOnly}
		}
		rows = append(rows, row)
	}
	state.DelegationMatrix = rows
}

func rateBps(part, whole int64) int {
	if whole <= 0 || part <= 0 {
		return 0
	}
	if part >= whole {
		return 10000
	}
	return int(part * 10000 / whole)
}

// healthScore starts at 100 and subtracts a stale penalty and scaled penalties
// below 90% collection and attendance. The score is clamped to 0..100.
func healthScore(stale bool, collectionBps, attendanceBps int) int {
	score := 100
	if stale {
		score -= 25
	}
	if collectionBps < 9000 {
		penalty := (9000 - collectionBps) * 30 / 9000
		if penalty > 30 {
			penalty = 30
		}
		score -= penalty
	}
	if attendanceBps < 9000 {
		penalty := (9000 - attendanceBps) * 20 / 9000
		if penalty > 20 {
			penalty = 20
		}
		score -= penalty
	}
	if score < 0 {
		return 0
	}
	if score > 100 {
		return 100
	}
	return score
}

func branchStale(snapshot BranchSnapshot, now time.Time, staleAfterHours int) bool {
	synced, err := time.Parse(time.RFC3339, strings.TrimSpace(snapshot.SyncedAt))
	if err != nil {
		return true
	}
	if staleAfterHours <= 0 {
		staleAfterHours = DefaultStaleAfterHours
	}
	return now.Sub(synced) > time.Duration(staleAfterHours)*time.Hour
}

func compareBranches(state State, now time.Time) []BranchComparison {
	out := make([]BranchComparison, 0, len(state.Branches))
	for _, snapshot := range state.Branches {
		stale := branchStale(snapshot, now, state.Settings.StaleAfterHours)
		collection := rateBps(snapshot.FeeCollectedMinor, snapshot.FeeExpectedMinor)
		attendance := rateBps(int64(snapshot.AttendancePresent), int64(snapshot.AttendanceTotal))
		students := int64(snapshot.ActiveStudents)
		perStudent := int64(0)
		if students > 0 {
			perStudent = snapshot.FeeCollectedMinor / students
		}
		risks := make([]string, 0, 3)
		if stale {
			risks = append(risks, RiskStale)
		} else {
			if collection < 9000 {
				risks = append(risks, RiskLowCollection)
			}
			if attendance < 8500 {
				risks = append(risks, RiskLowAttendance)
			}
		}
		out = append(out, BranchComparison{
			BranchID: snapshot.BranchID, BranchName: snapshot.BranchName,
			AsOfDate: snapshot.AsOfDate, SyncedAt: snapshot.SyncedAt,
			ActiveStudents:    snapshot.ActiveStudents,
			FeeCollectedMinor: snapshot.FeeCollectedMinor, FeeExpectedMinor: snapshot.FeeExpectedMinor,
			AttendancePresent: snapshot.AttendancePresent, AttendanceTotal: snapshot.AttendanceTotal,
			CashInMinor: snapshot.CashInMinor, ExpensesMinor: snapshot.ExpensesMinor,
			CollectionRateBps: collection, AttendanceRateBps: attendance,
			CollectedPerStudentMinor: perStudent,
			HealthScore:              healthScore(stale, collection, attendance),
			Stale:                    stale,
			Risks:                    risks,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].BranchID < out[j].BranchID })
	// League: fresh branches ordered by health score, then collection per
	// student, then branch id. Stale branches keep rank 0.
	fresh := make([]int, 0, len(out))
	for i := range out {
		if !out[i].Stale {
			fresh = append(fresh, i)
		}
	}
	sort.Slice(fresh, func(a, b int) bool {
		left, right := out[fresh[a]], out[fresh[b]]
		if left.HealthScore != right.HealthScore {
			return left.HealthScore > right.HealthScore
		}
		if left.CollectedPerStudentMinor != right.CollectedPerStudentMinor {
			return left.CollectedPerStudentMinor > right.CollectedPerStudentMinor
		}
		return left.BranchID < right.BranchID
	})
	for rank, index := range fresh {
		out[index].Rank = rank + 1
	}
	return out
}

func liveTotalsOf(branches []BranchComparison) LiveTotals {
	totals := LiveTotals{ExcludedStale: []string{}}
	for _, b := range branches {
		if b.Stale {
			totals.StaleBranches++
			totals.ExcludedStale = append(totals.ExcludedStale, b.BranchID)
			continue
		}
		totals.FreshBranches++
		totals.ActiveStudents += b.ActiveStudents
		totals.FeeCollectedMinor += b.FeeCollectedMinor
		totals.FeeExpectedMinor += b.FeeExpectedMinor
		totals.AttendancePresent += b.AttendancePresent
		totals.AttendanceTotal += b.AttendanceTotal
		totals.CashInMinor += b.CashInMinor
		totals.ExpensesMinor += b.ExpensesMinor
	}
	totals.CollectionRateBps = rateBps(totals.FeeCollectedMinor, totals.FeeExpectedMinor)
	totals.AttendanceRateBps = rateBps(int64(totals.AttendancePresent), int64(totals.AttendanceTotal))
	if totals.ActiveStudents > 0 {
		totals.CollectedPerStudentMinor = totals.FeeCollectedMinor / int64(totals.ActiveStudents)
	}
	return totals
}

func briefOf(branches []BranchComparison, state State) []BriefItem {
	items := []BriefItem{}
	for _, b := range branches {
		if b.Stale {
			items = append(items, BriefItem{Code: BriefStale, BranchID: b.BranchID})
			continue
		}
		if b.CollectionRateBps < 9000 {
			items = append(items, BriefItem{Code: BriefLowCollection, BranchID: b.BranchID})
		}
		if b.AttendanceRateBps < 8500 {
			items = append(items, BriefItem{Code: BriefLowAttendance, BranchID: b.BranchID})
		}
	}
	for _, t := range state.Transfers {
		if t.Status == TransferPending {
			items = append(items, BriefItem{Code: BriefPendingTransfer, BranchID: t.FromBranchID, Ref: t.ID})
		}
	}
	for _, e := range state.InterBranch {
		if e.Status == InterBranchPending {
			items = append(items, BriefItem{Code: BriefPendingInterBranch, BranchID: e.FromBranchID, Ref: e.ID})
		}
	}
	return items
}

func consolidatedOf(state State) ConsolidatedBooks {
	books := ConsolidatedBooks{
		Netted:    []PairNet{},
		Positions: []BranchPosition{},
	}
	type pair struct{ a, b string }
	pairs := map[pair]int64{}
	positions := map[string]*BranchPosition{}
	position := func(branch string) *BranchPosition {
		if p, ok := positions[branch]; ok {
			return p
		}
		p := &BranchPosition{BranchID: branch}
		positions[branch] = p
		return p
	}
	for _, entry := range state.InterBranch {
		if entry.Status != InterBranchPosted {
			continue
		}
		books.EliminationsMinor += entry.AmountMinor
		position(entry.FromBranchID).PayableMinor += entry.AmountMinor
		position(entry.ToBranchID).ReceivableMinor += entry.AmountMinor
		from, to := entry.FromBranchID, entry.ToBranchID
		if from < to {
			pairs[pair{from, to}] += entry.AmountMinor
		} else {
			pairs[pair{to, from}] -= entry.AmountMinor
		}
	}
	for key, netMinor := range pairs {
		if netMinor == 0 {
			continue
		}
		books.Netted = append(books.Netted, PairNet{FromBranchID: key.a, ToBranchID: key.b, NetMinor: netMinor})
	}
	sort.Slice(books.Netted, func(i, j int) bool {
		if books.Netted[i].FromBranchID != books.Netted[j].FromBranchID {
			return books.Netted[i].FromBranchID < books.Netted[j].FromBranchID
		}
		return books.Netted[i].ToBranchID < books.Netted[j].ToBranchID
	})
	for _, p := range positions {
		p.NetMinor = p.ReceivableMinor - p.PayableMinor
		books.NetGroupMinor += p.NetMinor
		books.Positions = append(books.Positions, *p)
	}
	sort.Slice(books.Positions, func(i, j int) bool { return books.Positions[i].BranchID < books.Positions[j].BranchID })
	return books
}

// resolveFee applies the latest branch overrides effective on a date to the
// unlocked heads of a structure. Locked heads never change.
func resolveFee(structure FeeStructure, branchID, onDate string) []FeeHead {
	heads := make([]FeeHead, len(structure.Heads))
	copy(heads, structure.Heads)
	overrides := make([]BranchOverride, 0, len(structure.Overrides))
	for _, o := range structure.Overrides {
		if o.BranchID == branchID && o.EffectiveFrom <= onDate {
			overrides = append(overrides, o)
		}
	}
	sort.SliceStable(overrides, func(i, j int) bool { return overrides[i].EffectiveFrom < overrides[j].EffectiveFrom })
	for _, o := range overrides {
		for _, h := range o.Heads {
			for i := range heads {
				if heads[i].Code == h.Code && !heads[i].Locked {
					heads[i].AmountMinor = h.AmountMinor
				}
			}
		}
	}
	return heads
}

func buildOverview(state State, now time.Time) Overview {
	branches := compareBranches(state, now)
	totals := liveTotalsOf(branches)
	league := []string{}
	for _, b := range branches {
		if !b.Stale && b.Rank > 0 {
			league = append(league, b.BranchID)
		}
	}
	transfers := state.Transfers
	if transfers == nil {
		transfers = []Transfer{}
	}
	interBranch := state.InterBranch
	if interBranch == nil {
		interBranch = []InterBranchEntry{}
	}
	structures := state.FeeStructures
	if structures == nil {
		structures = []FeeStructure{}
	}
	audit := state.Audit
	if audit == nil {
		audit = []AuditEvent{}
	}
	overview := Overview{
		GeneratedAt:      stamp(now),
		Settings:         state.Settings,
		Branches:         branches,
		LiveTotals:       totals,
		League:           league,
		Brief:            briefOf(branches, state),
		Transfers:        transfers,
		InterBranch:      interBranch,
		Consolidated:     consolidatedOf(state),
		FeeStructures:    structures,
		DelegationMatrix: state.DelegationMatrix,
		Audit:            audit,
	}
	overview.Empty = len(state.Branches) == 0 && len(state.Transfers) == 0 &&
		len(state.InterBranch) == 0 && len(state.FeeStructures) == 0
	return overview
}

func textOf(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func scopeOf(tenantID string) (string, error) {
	tenant := strings.TrimSpace(tenantID)
	if !isUUID(tenant) {
		return "", fmt.Errorf("%w: tenant must be a UUID", ErrScope)
	}
	return tenant, nil
}

// Inputs for the service and HTTP layer.

type BranchSnapshotInput struct {
	OperationID       string `json:"operationId"`
	BranchID          string `json:"branchId"`
	BranchName        string `json:"branchName"`
	AsOfDate          string `json:"asOfDate"`
	SyncedAt          string `json:"syncedAt"`
	ActiveStudents    int    `json:"activeStudents"`
	FeeCollectedMinor int64  `json:"feeCollectedMinor"`
	FeeExpectedMinor  int64  `json:"feeExpectedMinor"`
	AttendancePresent int    `json:"attendancePresent"`
	AttendanceTotal   int    `json:"attendanceTotal"`
	CashInMinor       int64  `json:"cashInMinor"`
	ExpensesMinor     int64  `json:"expensesMinor"`
}

type TransferInput struct {
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	StudentReference string `json:"studentReference"`
	FromBranchID     string `json:"fromBranchId"`
	ToBranchID       string `json:"toBranchId"`
	BalanceMinor     int64  `json:"balanceMinor"`
	Currency         string `json:"currency"`
	Reason           string `json:"reason"`
}

type TransferApproveInput struct {
	OperationID string `json:"operationId"`
}

type TransferReverseInput struct {
	OperationID string `json:"operationId"`
	Reason      string `json:"reason"`
}

type InterBranchInput struct {
	OperationID  string `json:"operationId"`
	FromBranchID string `json:"fromBranchId"`
	ToBranchID   string `json:"toBranchId"`
	AmountMinor  int64  `json:"amountMinor"`
	Currency     string `json:"currency"`
	Description  string `json:"description"`
}

type InterBranchApproveInput struct {
	OperationID string `json:"operationId"`
}

type FeeHeadInput struct {
	Code        string `json:"code"`
	Label       string `json:"label"`
	AmountMinor int64  `json:"amountMinor"`
	Locked      bool   `json:"locked"`
}

type FeeStructureInput struct {
	OperationID   string         `json:"operationId"`
	Name          string         `json:"name"`
	Currency      string         `json:"currency"`
	EffectiveFrom string         `json:"effectiveFrom"`
	Heads         []FeeHeadInput `json:"heads"`
	Publish       bool           `json:"publish"`
}

type PublishFeeInput struct {
	OperationID string `json:"operationId"`
}

type OverrideHeadInput struct {
	Code        string `json:"code"`
	AmountMinor int64  `json:"amountMinor"`
}

type FeeOverrideInput struct {
	OperationID   string              `json:"operationId"`
	BranchID      string              `json:"branchId"`
	EffectiveFrom string              `json:"effectiveFrom"`
	Reason        string              `json:"reason"`
	Heads         []OverrideHeadInput `json:"heads"`
}

type DelegationInput struct {
	OperationID string `json:"operationId"`
	Area        string `json:"area"`
	Mode        string `json:"mode"`
	Reason      string `json:"reason"`
}

type DelegationLockInput struct {
	Locked bool   `json:"locked"`
	Reason string `json:"reason"`
}
