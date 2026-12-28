// Package golive implements FAM-22 (Z-02, Z-03): go-live readiness gates and
// the parallel-run reconciliation console.
//
// Five gates (data, training, hardware, backups, approvals) must each be green
// or waived with a reason, and a rollback plan must be saved, before go-live is
// approved. Parallel-run days compare the legacy register count with CampusCore
// and a difference must be explained before go-live can pass.
//
// The document is tenant and branch scoped in school.go_live_state (tenant
// migration 046) with RLS and an optimistic version. Every change appends an
// audit event and is idempotent by operation id. Money is not used here.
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
	ActionRead    = "go-live.read"
	ActionWrite   = "go-live.write"
	ActionApprove = "go-live.approve"

	GateData      = "data"
	GateTraining  = "training"
	GateHardware  = "hardware"
	GateBackups   = "backups"
	GateApprovals = "approvals"

	GatePending = "pending"
	GateGreen   = "green"
	GateWaived  = "waived"
)

// GateKinds is the canonical checklist, in display order.
var GateKinds = []string{GateData, GateTraining, GateHardware, GateBackups, GateApprovals}

var (
	ErrScope      = errors.New("go-live: tenant and branch are required")
	ErrStore      = errors.New("go-live: store is not configured")
	ErrInvalid    = errors.New("go-live: invalid request")
	ErrNotFound   = errors.New("go-live: not found")
	ErrConflict   = errors.New("go-live: state changed on another device")
	ErrOpConflict = errors.New("go-live: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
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

func knownGateKind(kind string) bool {
	for _, candidate := range GateKinds {
		if candidate == kind {
			return true
		}
	}
	return false
}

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
	Kind         string `json:"kind"`
	Status       string `json:"status"`
	Owner        string `json:"owner"`
	Note         string `json:"note"`
	WaiverReason string `json:"waiverReason"`
}

type Gate struct {
	Kind         string `json:"kind"`
	Status       string `json:"status"`
	Owner        string `json:"owner"`
	Note         string `json:"note,omitempty"`
	WaiverReason string `json:"waiverReason,omitempty"`
	SignedOffBy  string `json:"signedOffBy,omitempty"`
	SignedOffAt  string `json:"signedOffAt,omitempty"`
}

type RollbackPlanInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Plan        string `json:"plan"`
	Owner       string `json:"owner"`
}

type RollbackPlan struct {
	Plan      string `json:"plan"`
	Owner     string `json:"owner"`
	UpdatedBy string `json:"updatedBy,omitempty"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

type CutoverInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
}

type Cutover struct {
	Approved   bool   `json:"approved"`
	ApprovedBy string `json:"approvedBy,omitempty"`
	ApprovedAt string `json:"approvedAt,omitempty"`
}

type ParallelDayInput struct {
	OperationID   string `json:"operationId"`
	BranchID      string `json:"branchId"`
	Date          string `json:"date"`
	RegisterCount int    `json:"registerCount"`
	CampusCount   int    `json:"campusCount"`
	Note          string `json:"note"`
}

type VarianceInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Explanation string `json:"explanation"`
}

type ParallelDay struct {
	ID            string `json:"id"`
	Date          string `json:"date"`
	RegisterCount int    `json:"registerCount"`
	CampusCount   int    `json:"campusCount"`
	Variance      int    `json:"variance"`
	Note          string `json:"note,omitempty"`
	Explanation   string `json:"explanation,omitempty"`
	ResolvedBy    string `json:"resolvedBy,omitempty"`
	ResolvedAt    string `json:"resolvedAt,omitempty"`
	RecordedBy    string `json:"recordedBy"`
	RecordedAt    string `json:"recordedAt"`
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
	Gates        map[string]Gate            `json:"gates"`
	RollbackPlan RollbackPlan               `json:"rollbackPlan"`
	Cutover      Cutover                    `json:"cutover"`
	ParallelDays []ParallelDay              `json:"parallelDays"`
	Audit        []AuditEvent               `json:"audit"`
	Operations   map[string]OperationRecord `json:"operations"`
}

type Overview struct {
	GeneratedAt      string        `json:"generatedAt"`
	Gates            []Gate        `json:"gates"`
	RollbackPlan     RollbackPlan  `json:"rollbackPlan"`
	Cutover          Cutover       `json:"cutover"`
	ParallelDays     []ParallelDay `json:"parallelDays"`
	SetupReadiness   setup.Meter   `json:"setupReadiness"`
	ReadinessPercent int           `json:"readinessPercent"`
	Ready            bool          `json:"ready"`
	Blocking         []string      `json:"blocking"`
	Empty            bool          `json:"empty"`
	AuditCount       int           `json:"auditCount"`
}

func ensureState(state *State) {
	if state.Gates == nil {
		state.Gates = map[string]Gate{}
	}
	if state.ParallelDays == nil {
		state.ParallelDays = []ParallelDay{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}
