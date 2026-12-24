// Package principal serves the principal and owner dashboards (FAM-15:
// P-01, P-03, P-06, P-07): live dashboard metrics with freshness and
// definitions, the principal daily console, the early-risk radar and anomaly
// alerts. Metrics and risks are append-only; resolutions and anomaly reviews
// are appended, never overwritten. Each figure carries its refresh time and a
// derived freshness state, so stale data is never shown as live.
package principal

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead  = "principal.read"
	ActionWrite = "principal.write"

	FreshnessFresh = "fresh"
	FreshnessStale = "stale"

	RiskOpen     = "open"
	RiskResolved = "resolved"

	AnomalyOpen         = "open"
	AnomalyAcknowledged = "acknowledged"
	AnomalyDismissed    = "dismissed"

	staleAfter = 30 * time.Minute
)

var (
	ErrScope      = errors.New("principal: tenant and branch are required")
	ErrStore      = errors.New("principal: store is not configured")
	ErrInvalid    = errors.New("principal: invalid request")
	ErrNotFound   = errors.New("principal: not found")
	ErrConflict   = errors.New("principal: state changed on another device")
	ErrOpConflict = errors.New("principal: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	keyPattern  = regexp.MustCompile(`^[a-z][a-z0-9_]{0,59}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "principal rule refused the request"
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

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

// MetricSnapshot is one recorded dashboard figure with its definition, source
// tables and refresh time. Snapshots are append-only; the overview shows the
// latest snapshot per metric key with derived freshness.
type MetricSnapshot struct {
	ID           string   `json:"id"`
	Key          string   `json:"key"`
	Label        string   `json:"label"`
	Value        int64    `json:"value"`
	Unit         string   `json:"unit"`
	PeriodDate   string   `json:"periodDate"`
	Definition   string   `json:"definition"`
	SourceTables []string `json:"sourceTables"`
	RefreshedAt  string   `json:"refreshedAt"`
	RecordedBy   string   `json:"recordedBy"`
}

// Metric is a snapshot with the freshness derived at read time.
type Metric struct {
	MetricSnapshot
	AgeSeconds int64  `json:"ageSeconds"`
	Stale      bool   `json:"stale"`
	Freshness  string `json:"freshness"`
}

// AttentionClass is a class the principal must look at today (P-03).
type AttentionClass struct {
	ID        string `json:"id"`
	ClassName string `json:"className"`
	Reason    string `json:"reason"`
	At        string `json:"at"`
	By        string `json:"by"`
}

// RiskEvent is an append-only follow-up on a risk radar item.
type RiskEvent struct {
	ID       string `json:"id"`
	Decision string `json:"decision"`
	Note     string `json:"note"`
	At       string `json:"at"`
	By       string `json:"by"`
}

// Risk is one early-risk radar item with an explainable score (P-06).
type Risk struct {
	ID              string      `json:"id"`
	Category        string      `json:"category"`
	Title           string      `json:"title"`
	Reason          string      `json:"reason"`
	SuggestedAction string      `json:"suggestedAction"`
	Factors         []string    `json:"factors"`
	Score           int         `json:"score"`
	SubjectType     string      `json:"subjectType,omitempty"`
	SubjectID       string      `json:"subjectId,omitempty"`
	OwnerCall       bool        `json:"ownerCall"`
	Status          string      `json:"status"`
	DetectedAt      string      `json:"detectedAt"`
	DetectedBy      string      `json:"detectedBy"`
	Events          []RiskEvent `json:"events"`
}

// AnomalyReview is an append-only acknowledgement or dismissal of an alert.
type AnomalyReview struct {
	ID       string `json:"id"`
	Decision string `json:"decision"`
	Note     string `json:"note"`
	At       string `json:"at"`
	By       string `json:"by"`
}

// Anomaly is a ranked, explained alert raised when an observed figure is
// above its baseline by at least the stated threshold (P-07).
type Anomaly struct {
	ID               string          `json:"id"`
	Kind             string          `json:"kind"`
	Observed         int64           `json:"observed"`
	Baseline         int64           `json:"baseline"`
	ThresholdPercent int             `json:"thresholdPercent"`
	DeviationPercent int             `json:"deviationPercent"`
	Score            int             `json:"score"`
	Explanation      string          `json:"explanation"`
	SubjectRef       string          `json:"subjectRef,omitempty"`
	Status           string          `json:"status"`
	DetectedAt       string          `json:"detectedAt"`
	DetectedBy       string          `json:"detectedBy"`
	Reviews          []AnomalyReview `json:"reviews"`
}

type State struct {
	Version    int64                      `json:"-"`
	Metrics    []MetricSnapshot           `json:"metrics"`
	Attention  []AttentionClass           `json:"attentionClasses"`
	Risks      []Risk                     `json:"risks"`
	Anomalies  []Anomaly                  `json:"anomalies"`
	Audit      []AuditEvent               `json:"audit"`
	Operations map[string]OperationRecord `json:"operations"`
}

func normalizeRisk(risk *Risk) {
	if risk.Factors == nil {
		risk.Factors = []string{}
	}
	if risk.Events == nil {
		risk.Events = []RiskEvent{}
	}
	risk.Status = riskStatus(risk.Events)
}

func riskStatus(events []RiskEvent) string {
	status := RiskOpen
	for _, event := range events {
		if event.Decision == RiskResolved {
			status = RiskResolved
		}
	}
	return status
}

func normalizeAnomaly(anomaly *Anomaly) {
	if anomaly.Reviews == nil {
		anomaly.Reviews = []AnomalyReview{}
	}
	anomaly.Status = anomalyStatus(anomaly.Reviews)
}

func anomalyStatus(reviews []AnomalyReview) string {
	if len(reviews) == 0 {
		return AnomalyOpen
	}
	return reviews[len(reviews)-1].Decision
}

func ensureState(state *State) {
	if state.Metrics == nil {
		state.Metrics = []MetricSnapshot{}
	}
	for i := range state.Metrics {
		if state.Metrics[i].SourceTables == nil {
			state.Metrics[i].SourceTables = []string{}
		}
	}
	if state.Attention == nil {
		state.Attention = []AttentionClass{}
	}
	if state.Risks == nil {
		state.Risks = []Risk{}
	}
	for i := range state.Risks {
		normalizeRisk(&state.Risks[i])
	}
	if state.Anomalies == nil {
		state.Anomalies = []Anomaly{}
	}
	for i := range state.Anomalies {
		normalizeAnomaly(&state.Anomalies[i])
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

// Overview is the branch dashboard: latest metrics with freshness, the derived
// health score, the principal console, ranked risks and anomaly alerts.
type Overview struct {
	Metrics          []Metric         `json:"metrics"`
	HealthScore      int              `json:"healthScore"`
	HealthBasis      []string         `json:"healthBasis"`
	AttentionClasses []AttentionClass `json:"attentionClasses"`
	Risks            []Risk           `json:"risks"`
	OwnerCallList    []Risk           `json:"ownerCallList"`
	Anomalies        []Anomaly        `json:"anomalies"`
	StaleMetrics     int              `json:"staleMetrics"`
	OpenRisks        int              `json:"openRisks"`
	OpenAnomalies    int              `json:"openAnomalies"`
	GeneratedAt      string           `json:"generatedAt"`
	AuditCount       int              `json:"auditCount"`
}

type MetricInput struct {
	BranchID     string   `json:"branchId"`
	OperationID  string   `json:"operationId"`
	Key          string   `json:"key"`
	Label        string   `json:"label"`
	Value        int64    `json:"value"`
	Unit         string   `json:"unit"`
	PeriodDate   string   `json:"periodDate"`
	Definition   string   `json:"definition"`
	SourceTables []string `json:"sourceTables"`
}

type AttentionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	ClassName   string `json:"className"`
	Reason      string `json:"reason"`
}

type RiskInput struct {
	BranchID        string   `json:"branchId"`
	OperationID     string   `json:"operationId"`
	Category        string   `json:"category"`
	Title           string   `json:"title"`
	Reason          string   `json:"reason"`
	SuggestedAction string   `json:"suggestedAction"`
	Factors         []string `json:"factors,omitempty"`
	Score           int      `json:"score"`
	SubjectType     string   `json:"subjectType,omitempty"`
	SubjectID       string   `json:"subjectId,omitempty"`
	OwnerCall       bool     `json:"ownerCall"`
}

type RiskResolveInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Note        string `json:"note"`
}

type AnomalyInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	Kind             string `json:"kind"`
	Observed         int64  `json:"observed"`
	Baseline         int64  `json:"baseline"`
	ThresholdPercent int    `json:"thresholdPercent"`
	SubjectRef       string `json:"subjectRef,omitempty"`
	Detail           string `json:"detail,omitempty"`
}

type AnomalyReviewInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
	Note        string `json:"note"`
}

func validUnit(v string) bool {
	return v == "percent" || v == "count" || v == "minor_units"
}

func validRiskCategory(v string) bool {
	switch v {
	case "unpaid_salaries", "cash_mismatch", "expiry", "repeated_absence", "fee_arrears", "other":
		return true
	}
	return false
}

func validAnomalyKind(v string) bool {
	switch v {
	case "waiver_outside_policy", "edit_after_close", "unusual_cash", "mass_export", "salary_variance":
		return true
	}
	return false
}

func validSubjectType(v string) bool {
	return v == "guardian" || v == "student" || v == "staff"
}

func validDate(v string) bool {
	if len(v) != 10 {
		return false
	}
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func anomalyKindLabel(kind string) string {
	switch kind {
	case "waiver_outside_policy":
		return "Waiver outside policy"
	case "edit_after_close":
		return "Edit after close"
	case "unusual_cash":
		return "Unusual cash"
	case "mass_export":
		return "Mass export"
	case "salary_variance":
		return "Salary variance"
	}
	return "Anomaly"
}

// healthMetricKeys are the figures that feed the school health score.
var healthMetricKeys = []string{"attendance_rate", "collection_rate", "salary_status", "app_reach"}
