// Package golive implements FAM-22 (Z-02 and Z-03): go-live readiness gates
// with owner sign-off and rollback plan, and the parallel-run reconciliation
// console with daily comparisons and variance explanations.
//
// Z-01 (migration studio import) is delivered by server/internal/imports. The
// Z-02 also reads the T-19 guided setup readiness meter owned by
// server/internal/customisation_studio and blocks cut-over until every gate is
// green or waived with a reason, every setup step is resolved, the owner has
// signed off and a rollback plan is recorded.
//
// The document is tenant and branch scoped in school.go_live_state (tenant
// migration 046) with RLS and an optimistic version. Every state change appends
// an audit event and is idempotent by operation id.
package golive

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	setup "campuscore/server/internal/customisation_studio"
)

const (
	ActionRead    = "golive.read"
	ActionWrite   = "golive.write"
	ActionApprove = "golive.approve"

	GateData      = "data"
	GateTraining  = "training"
	GateHardware  = "hardware"
	GateBackups   = "backups"
	GateApprovals = "approvals"

	GatePending = "pending"
	GateGreen   = "green"
	GateWaived  = "waived"

	VarianceOpen     = "open"
	VarianceResolved = "resolved"

	StatusNotReady = "not_ready"
	StatusReady    = "ready"
	StatusLive     = "live"

	BlockerSetupReadiness = "setup_readiness_incomplete"
	BlockerSignoff        = "owner_signoff_missing"
	BlockerRollback       = "rollback_plan_missing"

	maxMetricValue int64 = 1_000_000_000_000_000
)

var canonicalGateKeys = []string{
	GateData, GateTraining, GateHardware, GateBackups, GateApprovals,
}

var gateTitles = map[string]string{
	GateData:      "Data",
	GateTraining:  "Training",
	GateHardware:  "Hardware",
	GateBackups:   "Backups",
	GateApprovals: "Approvals",
}

var (
	ErrScope      = errors.New("go-live: tenant and branch are required")
	ErrStore      = errors.New("go-live: store is not configured")
	ErrInvalid    = errors.New("go-live: invalid request")
	ErrNotFound   = errors.New("go-live: not found")
	ErrConflict   = errors.New("go-live: state changed on another device")
	ErrOpConflict = errors.New("go-live: operation id was used for another payload")

	uuidPattern      = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	metricKeyPattern = regexp.MustCompile(`^[a-z][a-z0-9_.-]*$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "go-live rule refused the request"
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

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validDate(value string) bool {
	if len(value) != 10 {
		return false
	}
	_, err := time.Parse("2006-01-02", value)
	return err == nil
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

type GateInput struct {
	OperationID  string `json:"operationId"`
	BranchID     string `json:"branchId"`
	Gate         string `json:"gate"`
	Status       string `json:"status"`
	Owner        string `json:"owner"`
	Evidence     string `json:"evidence"`
	WaiverReason string `json:"waiverReason"`
}

type SignoffInput struct {
	OperationID  string `json:"operationId"`
	BranchID     string `json:"branchId"`
	OwnerName    string `json:"ownerName"`
	RollbackPlan string `json:"rollbackPlan"`
	Note         string `json:"note"`
}

type CutoverInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Note        string `json:"note"`
}

type MetricInput struct {
	Key           string `json:"key"`
	Label         string `json:"label"`
	RegisterValue int64  `json:"registerValue"`
	SystemValue   int64  `json:"systemValue"`
}

type ParallelDayInput struct {
	OperationID string        `json:"operationId"`
	BranchID    string        `json:"branchId"`
	Date        string        `json:"date"`
	SourceLabel string        `json:"sourceLabel"`
	Note        string        `json:"note"`
	Metrics     []MetricInput `json:"metrics"`
}

type ResolveVarianceInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Explanation string `json:"explanation"`
}

type Gate struct {
	Key          string `json:"key"`
	Title        string `json:"title"`
	Status       string `json:"status"`
	Owner        string `json:"owner"`
	Evidence     string `json:"evidence,omitempty"`
	WaiverReason string `json:"waiverReason,omitempty"`
	DecidedBy    string `json:"decidedBy,omitempty"`
	DecidedAt    string `json:"decidedAt,omitempty"`
	UpdatedBy    string `json:"updatedBy,omitempty"`
	UpdatedAt    string `json:"updatedAt,omitempty"`
}

type Signoff struct {
	OwnerName    string `json:"ownerName,omitempty"`
	RollbackPlan string `json:"rollbackPlan,omitempty"`
	SignedOffBy  string `json:"signedOffBy,omitempty"`
	SignedOffAt  string `json:"signedOffAt,omitempty"`
	Note         string `json:"note,omitempty"`
}

type Cutover struct {
	Live bool   `json:"live"`
	By   string `json:"by,omitempty"`
	At   string `json:"at,omitempty"`
	Note string `json:"note,omitempty"`
}

type Metric struct {
	Key           string `json:"key"`
	Label         string `json:"label"`
	RegisterValue int64  `json:"registerValue"`
	SystemValue   int64  `json:"systemValue"`
	Difference    int64  `json:"difference"`
}

type ParallelDay struct {
	ID            string   `json:"id"`
	Date          string   `json:"date"`
	SourceLabel   string   `json:"sourceLabel"`
	Note          string   `json:"note,omitempty"`
	Metrics       []Metric `json:"metrics"`
	Matched       bool     `json:"matched"`
	VarianceCount int      `json:"varianceCount"`
	RecordedBy    string   `json:"recordedBy"`
	RecordedAt    string   `json:"recordedAt"`
}

type Variance struct {
	ID            string `json:"id"`
	DayID         string `json:"dayId"`
	Date          string `json:"date"`
	MetricKey     string `json:"metricKey"`
	MetricLabel   string `json:"metricLabel"`
	RegisterValue int64  `json:"registerValue"`
	SystemValue   int64  `json:"systemValue"`
	Difference    int64  `json:"difference"`
	Status        string `json:"status"`
	Explanation   string `json:"explanation,omitempty"`
	ResolvedBy    string `json:"resolvedBy,omitempty"`
	ResolvedAt    string `json:"resolvedAt,omitempty"`
	CreatedAt     string `json:"createdAt"`
}

type AuditEvent struct {
	ID       string `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	BranchID string `json:"branchId"`
	TargetID string `json:"targetId"`
	Detail   string `json:"detail"`
	At       string `json:"at"`
}

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	Actor    string `json:"actor,omitempty"`
	ResultID string `json:"resultId"`
}

type State struct {
	Version      int64                      `json:"version"`
	Gates        []Gate                     `json:"gates"`
	Signoff      Signoff                    `json:"signoff"`
	Cutover      Cutover                    `json:"cutover"`
	ParallelDays []ParallelDay              `json:"parallelDays"`
	Variances    []Variance                 `json:"variances"`
	Audit        []AuditEvent               `json:"audit"`
	Operations   map[string]OperationRecord `json:"operations"`
}

type Overview struct {
	GeneratedAt    string        `json:"generatedAt"`
	Status         string        `json:"status"`
	Gates          []Gate        `json:"gates"`
	SetupReadiness setup.Meter   `json:"setupReadiness"`
	Signoff        Signoff       `json:"signoff"`
	Cutover        Cutover       `json:"cutover"`
	Blockers       []string      `json:"blockers"`
	ParallelDays   []ParallelDay `json:"parallelDays"`
	Variances      []Variance    `json:"variances"`
	OpenVariances  int           `json:"openVariances"`
	AuditCount     int           `json:"auditCount"`
	Empty          bool          `json:"empty"`
}

func ensureState(state *State) {
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if state.ParallelDays == nil {
		state.ParallelDays = []ParallelDay{}
	}
	if state.Variances == nil {
		state.Variances = []Variance{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	existing := make(map[string]Gate, len(state.Gates))
	for _, gate := range state.Gates {
		existing[strings.ToLower(strings.TrimSpace(gate.Key))] = gate
	}
	gates := make([]Gate, 0, len(canonicalGateKeys))
	for _, key := range canonicalGateKeys {
		gate, ok := existing[key]
		if !ok {
			gate = Gate{Key: key, Status: GatePending}
		}
		gate.Key = key
		gate.Title = gateTitles[key]
		if strings.TrimSpace(gate.Status) == "" {
			gate.Status = GatePending
		}
		gates = append(gates, gate)
	}
	state.Gates = gates
	for i := range state.ParallelDays {
		if state.ParallelDays[i].Metrics == nil {
			state.ParallelDays[i].Metrics = []Metric{}
		}
	}
}

func gateTitle(key string) string {
	if title, ok := gateTitles[key]; ok {
		return title
	}
	return key
}

func blockerLabel(code string) string {
	if code == BlockerSetupReadiness || strings.HasPrefix(code, BlockerSetupReadiness+":") {
		step := strings.TrimPrefix(code, BlockerSetupReadiness)
		step = strings.TrimPrefix(step, ":")
		if step == "" {
			return "setup readiness is incomplete"
		}
		return "setup step " + setup.StepLabel(step) + " is pending"
	}
	switch code {
	case BlockerSignoff:
		return "owner sign-off missing"
	case BlockerRollback:
		return "rollback plan missing"
	}
	if strings.HasPrefix(code, "gate_") {
		return "gate " + strings.ToLower(gateTitle(strings.TrimPrefix(code, "gate_"))) + " is pending"
	}
	return code
}

func blockerMessage(codes []string) string {
	parts := make([]string, 0, len(codes))
	for _, code := range codes {
		parts = append(parts, blockerLabel(code))
	}
	return strings.Join(parts, ", ")
}
