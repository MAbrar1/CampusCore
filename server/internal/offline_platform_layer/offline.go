// Package offlineplatform implements OF-03, OF-08 and OF-15: the offline tier
// registry, on-device Urdu/search OCR confirmations and the per-installation
// offline capability self-test.
//
// OF-03 reads the catalogue-generated tier registry, so every feature has one
// tier (T1, T2 or T3). OF-08 records human-confirmed OCR fields as append-only
// evidence; unconfirmed or low-confidence fields are refused. OF-15 records a
// self-test report only when all eight probes ran, so a missing probe can never
// be reported healthy. Every command checks permission, tenant, branch and the
// published plan entitlement; state changes append a tenant audit event. No raw
// OCR text or PII is logged.
package offlineplatform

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
)

const (
	ActionRead  = "offline.read"
	ActionWrite = "offline.write"

	FeatureOfflinePlatform = "offline_platform"

	DocumentRegister = "register"
	DocumentCNIC     = "cnic"

	ProbePass  = "pass"
	ProbeWarn  = "warn"
	ProbeBlock = "block"

	ProbeLocalDatabase     = "local_database"
	ProbeKeys              = "keys"
	ProbeCacheAge          = "cache_age"
	ProbePrinterBridge     = "printer_bridge"
	ProbeQueueCapacity     = "queue_capacity"
	ProbeModelPackSignature = "model_pack_signature"
	ProbeEdgeNode          = "edge_node"
	ProbeLeaseFreshness    = "lease_freshness"
)

// RequiredProbes are the eight checks a self-test report must include. The
// order is the order shown to staff.
var RequiredProbes = []string{
	ProbeLocalDatabase,
	ProbeKeys,
	ProbeCacheAge,
	ProbePrinterBridge,
	ProbeQueueCapacity,
	ProbeModelPackSignature,
	ProbeEdgeNode,
	ProbeLeaseFreshness,
}

var (
	ErrInvalid            = errors.New("offline platform: invalid request")
	ErrStore              = errors.New("offline platform: store is not configured")
	ErrScope              = errors.New("offline platform: tenant and branch are required")
	ErrNotFound           = errors.New("offline platform: not found")
	ErrUnknownBranch      = errors.New("offline platform: unknown branch")
	ErrOperationConflict  = errors.New("offline platform: operation id was used for another payload")
	ErrEntitlementMissing = errors.New("offline platform: published entitlement is missing")
	ErrFeatureDisabled    = errors.New("offline platform: feature is disabled on the plan")
	ErrEntitlementDenied  = errors.New("offline platform: plan does not allow this action")

	uuidPattern    = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	digitsPattern  = regexp.MustCompile(`^[0-9]+$`)
)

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

// FeatureTierEntry is one catalogue feature and its single offline tier.
type FeatureTierEntry struct {
	ID     string `json:"id"`
	Module string `json:"module"`
	Name   string `json:"name"`
	Tier   string `json:"tier"`
}

// Registry is the server view of the OF-03 tier registry.
type Registry struct {
	Features []FeatureTierEntry `json:"features"`
	Counts   map[string]int     `json:"counts"`
	Total    int                `json:"total"`
}

// RegistryOf builds the tier registry response from the generated catalogue
// rows. It counts T1, T2 and T3 so a missing tier is visible at once.
func RegistryOf(entries []FeatureTierEntry) Registry {
	out := Registry{Features: make([]FeatureTierEntry, 0, len(entries)), Counts: map[string]int{"T1": 0, "T2": 0, "T3": 0}}
	for _, entry := range entries {
		out.Features = append(out.Features, entry)
		out.Counts[entry.Tier]++
	}
	out.Total = len(out.Features)
	return out
}

// TierFor returns the one declared tier for a feature, or false when unknown.
func TierFor(featureID string) (string, bool) {
	for _, entry := range CatalogueTiers {
		if entry.ID == featureID {
			return entry.Tier, true
		}
	}
	return "", false
}

// Entitlement is the published plan policy for the tenant. Present is false
// when no snapshot exists, which fails closed.
type Entitlement struct {
	Present         bool
	PlanCode        string
	PlanPermissions []string
	Features        map[string]bool
}

// OCRField is one extracted field shown to staff for confirmation.
type OCRField struct {
	Key        string `json:"key"`
	Value      string `json:"value"`
	Confidence int    `json:"confidence"`
	Confirmed  bool   `json:"confirmed"`
}

// OCRConfirmInput confirms fields read from a register or CNIC on the device
// or Edge Node. Every field must be explicitly confirmed by a person.
type OCRConfirmInput struct {
	OperationID  string     `json:"operationId"`
	BranchID     string     `json:"branchId"`
	DocumentKind string     `json:"documentKind"`
	Fields       []OCRField `json:"fields"`
}

// OCRConfirmation is one append-only human confirmation record.
type OCRConfirmation struct {
	ID           string     `json:"id"`
	OperationID  string     `json:"operationId"`
	BranchID     string     `json:"branchId"`
	DocumentKind string     `json:"documentKind"`
	Fields       []OCRField `json:"fields"`
	ActorID      string     `json:"actorId"`
	CreatedAt    string     `json:"createdAt"`
	Hash         string     `json:"-"`
}

// ProbeCheck is one self-test probe result.
type ProbeCheck struct {
	Name        string `json:"name"`
	Status      string `json:"status"`
	Detail      string `json:"detail"`
	Remediation string `json:"remediation"`
	Observed    bool   `json:"observed"`
}

// SelfTestInput is the device's self-test report to record.
type SelfTestInput struct {
	OperationID string       `json:"operationId"`
	BranchID    string       `json:"branchId"`
	DeviceID    string       `json:"deviceId"`
	Checks      []ProbeCheck `json:"checks"`
}

// SelfTestReport is one append-only self-test report. Healthy is computed by
// the server from the actual probes, never trusted from the client.
type SelfTestReport struct {
	ID          string       `json:"id"`
	OperationID string       `json:"operationId"`
	BranchID    string       `json:"branchId"`
	DeviceID    string       `json:"deviceId"`
	Checks      []ProbeCheck `json:"checks"`
	Summary     map[string]int `json:"summary"`
	Healthy     bool         `json:"healthy"`
	ActorID     string       `json:"actorId"`
	CreatedAt   string       `json:"createdAt"`
	Hash        string       `json:"-"`
}

func textOf(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len([]rune(trimmed)) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func hashOf(payload any) string {
	raw, _ := json.Marshal(payload)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validateOCRInput(in OCRConfirmInput) (OCRConfirmInput, error) {
	op, err := textOf(in.OperationID, 200, "operationId", true)
	if err != nil {
		return OCRConfirmInput{}, err
	}
	branch := strings.TrimSpace(in.BranchID)
	if !isUUID(branch) {
		return OCRConfirmInput{}, fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	kind := strings.TrimSpace(in.DocumentKind)
	if kind != DocumentRegister && kind != DocumentCNIC {
		return OCRConfirmInput{}, fmt.Errorf("%w: documentKind must be register or cnic", ErrInvalid)
	}
	if len(in.Fields) == 0 || len(in.Fields) > 40 {
		return OCRConfirmInput{}, fmt.Errorf("%w: between 1 and 40 fields are required", ErrInvalid)
	}
	seen := map[string]struct{}{}
	fields := make([]OCRField, 0, len(in.Fields))
	for _, field := range in.Fields {
		key, err := textOf(field.Key, 60, "field key", true)
		if err != nil {
			return OCRConfirmInput{}, err
		}
		if _, dup := seen[key]; dup {
			return OCRConfirmInput{}, fmt.Errorf("%w: duplicate field %s", ErrInvalid, key)
		}
		seen[key] = struct{}{}
		value, err := textOf(field.Value, 300, "field value", true)
		if err != nil {
			return OCRConfirmInput{}, err
		}
		if field.Confidence < 0 || field.Confidence > 100 {
			return OCRConfirmInput{}, fmt.Errorf("%w: confidence must be between 0 and 100", ErrInvalid)
		}
		if !field.Confirmed {
			return OCRConfirmInput{}, fmt.Errorf("%w: every OCR field needs human confirmation", ErrInvalid)
		}
		if strings.EqualFold(key, "cnic") {
			digits := strings.NewReplacer("-", "", " ", "").Replace(value)
			if len(digits) != 13 || !digitsPattern.MatchString(digits) {
				return OCRConfirmInput{}, fmt.Errorf("%w: CNIC must contain 13 digits", ErrInvalid)
			}
		}
		fields = append(fields, OCRField{Key: key, Value: value, Confidence: field.Confidence, Confirmed: true})
	}
	return OCRConfirmInput{OperationID: op, BranchID: branch, DocumentKind: kind, Fields: fields}, nil
}

func validateSelfTest(in SelfTestInput) (SelfTestInput, error) {
	op, err := textOf(in.OperationID, 200, "operationId", true)
	if err != nil {
		return SelfTestInput{}, err
	}
	branch := strings.TrimSpace(in.BranchID)
	if !isUUID(branch) {
		return SelfTestInput{}, fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	device, err := textOf(in.DeviceID, 200, "deviceId", false)
	if err != nil {
		return SelfTestInput{}, err
	}
	required := map[string]bool{}
	for _, name := range RequiredProbes {
		required[name] = true
	}
	seen := map[string]struct{}{}
	checks := make([]ProbeCheck, 0, len(in.Checks))
	for _, check := range in.Checks {
		name := strings.TrimSpace(check.Name)
		if !required[name] {
			return SelfTestInput{}, fmt.Errorf("%w: unknown probe %s", ErrInvalid, name)
		}
		if _, dup := seen[name]; dup {
			return SelfTestInput{}, fmt.Errorf("%w: duplicate probe %s", ErrInvalid, name)
		}
		seen[name] = struct{}{}
		status := strings.TrimSpace(check.Status)
		if status != ProbePass && status != ProbeWarn && status != ProbeBlock {
			return SelfTestInput{}, fmt.Errorf("%w: probe status must be pass, warn or block", ErrInvalid)
		}
		detail, err := textOf(check.Detail, 300, "probe detail", true)
		if err != nil {
			return SelfTestInput{}, err
		}
		remediation, err := textOf(check.Remediation, 300, "probe remediation", false)
		if err != nil {
			return SelfTestInput{}, err
		}
		if !check.Observed {
			return SelfTestInput{}, fmt.Errorf("%w: probe %s has no observed result", ErrInvalid, name)
		}
		if status != ProbePass && remediation == "" {
			return SelfTestInput{}, fmt.Errorf("%w: probe %s needs a remediation", ErrInvalid, name)
		}
		checks = append(checks, ProbeCheck{Name: name, Status: status, Detail: detail, Remediation: remediation, Observed: true})
	}
	if len(seen) != len(RequiredProbes) {
		return SelfTestInput{}, fmt.Errorf("%w: all eight probes are required", ErrInvalid)
	}
	return SelfTestInput{OperationID: op, BranchID: branch, DeviceID: device, Checks: checks}, nil
}

func selfTestSummary(checks []ProbeCheck) (map[string]int, bool) {
	summary := map[string]int{ProbePass: 0, ProbeWarn: 0, ProbeBlock: 0}
	healthy := len(checks) == len(RequiredProbes)
	for _, check := range checks {
		summary[check.Status]++
		if !check.Observed || check.Status != ProbePass || strings.TrimSpace(check.Detail) == "" {
			healthy = false
		}
	}
	return summary, healthy
}

func entitlementAllows(ent Entitlement, action string) error {
	if !ent.Present {
		return ErrEntitlementMissing
	}
	if !ent.Features[FeatureOfflinePlatform] {
		return ErrFeatureDisabled
	}
	for _, permission := range ent.PlanPermissions {
		value := strings.TrimSpace(permission)
		if value == "*" || value == action {
			return nil
		}
	}
	return ErrEntitlementDenied
}
