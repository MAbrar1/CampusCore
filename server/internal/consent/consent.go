// Package consent serves the consent registry, data-subject request desk,
// policy library with tamper-evident acknowledgements and legal pack templates
// (FAM-14: O-05, O-06, O-04, O-08). Consent, policy versions, acknowledgements
// and legal templates are append-only; withdrawal is a new consent record.
package consent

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
	ActionConsentRead  = "consent.read"
	ActionConsentWrite = "consent.write"
	ActionDSRRead      = "dsr.read"
	ActionDSRWrite     = "dsr.write"
	ActionPolicyRead   = "policy.read"
	ActionPolicyWrite  = "policy.write"
	ActionLegalRead    = "legal.read"
	ActionLegalWrite   = "legal.write"

	ConsentGranted   = "granted"
	ConsentWithdrawn = "withdrawn"

	RequestOpen       = "open"
	RequestInProgress = "in_progress"
	RequestClosed     = "closed"
	RequestRejected   = "rejected"
)

var (
	ErrScope      = errors.New("consent: tenant and branch are required")
	ErrStore      = errors.New("consent: store is not configured")
	ErrInvalid    = errors.New("consent: invalid request")
	ErrNotFound   = errors.New("consent: not found")
	ErrConflict   = errors.New("consent: state changed on another device")
	ErrOpConflict = errors.New("consent: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "consent rule refused the request"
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

func digestChain(previous, versionID, actor, at string) string {
	sum := sha256.Sum256([]byte(previous + "|" + versionID + "|" + actor + "|" + at))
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

// AccessEvent records a read of the request desk (restricted records).
type AccessEvent struct {
	ID      string    `json:"id"`
	Actor   string    `json:"actor"`
	Section string    `json:"section"`
	At      time.Time `json:"at"`
}

type ConsentRecord struct {
	ID            string `json:"id"`
	SubjectType   string `json:"subjectType"`
	SubjectID     string `json:"subjectId"`
	Purpose       string `json:"purpose"`
	Scope         string `json:"scope,omitempty"`
	PolicyVersion string `json:"policyVersion"`
	Decision      string `json:"decision"`
	Proof         string `json:"proof,omitempty"`
	ExpiresAt     string `json:"expiresAt,omitempty"`
	MediaIncluded bool   `json:"mediaIncluded"`
	RecordedBy    string `json:"recordedBy"`
	RecordedAt    string `json:"recordedAt"`
}

type ConsentEffective struct {
	SubjectType string `json:"subjectType"`
	SubjectID   string `json:"subjectId"`
	Purpose     string `json:"purpose"`
	Decision    string `json:"decision"`
	ExpiresAt   string `json:"expiresAt,omitempty"`
	Effective   bool   `json:"effective"`
	RecordedAt  string `json:"recordedAt"`
}

type MediaDeletionEvent struct {
	ID          string `json:"id"`
	SubjectType string `json:"subjectType"`
	SubjectID   string `json:"subjectId"`
	Purpose     string `json:"purpose"`
	Status      string `json:"status"`
	At          string `json:"at"`
	By          string `json:"by"`
}

type MediaDeletion struct {
	ID          string `json:"id"`
	SubjectType string `json:"subjectType"`
	SubjectID   string `json:"subjectId"`
	Purpose     string `json:"purpose"`
	Status      string `json:"status"`
	RequestedAt string `json:"requestedAt"`
	CompletedAt string `json:"completedAt,omitempty"`
	CompletedBy string `json:"completedBy,omitempty"`
}

type DSRExport struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Note string `json:"note,omitempty"`
	At   string `json:"at"`
	By   string `json:"by"`
}

type DSREvent struct {
	ID     string `json:"id"`
	Action string `json:"action"`
	Note   string `json:"note,omitempty"`
	At     string `json:"at"`
	By     string `json:"by"`
}

type DataRequest struct {
	ID               string      `json:"id"`
	Requester        string      `json:"requester"`
	RequesterContact string      `json:"requesterContact,omitempty"`
	SubjectType      string      `json:"subjectType"`
	SubjectID        string      `json:"subjectId"`
	Kind             string      `json:"kind"`
	Details          string      `json:"details"`
	Status           string      `json:"status"`
	DueAt            string      `json:"dueAt"`
	RequiredExports  []string    `json:"requiredExports"`
	Exports          []DSRExport `json:"exports"`
	Events           []DSREvent  `json:"events"`
	CreatedBy        string      `json:"createdBy"`
	CreatedAt        string      `json:"createdAt"`
}

type PolicyVersion struct {
	ID          string `json:"id"`
	PolicyKey   string `json:"policyKey"`
	Title       string `json:"title"`
	Body        string `json:"body"`
	Version     int    `json:"version"`
	RequiresAck bool   `json:"requiresAck"`
	PublishedBy string `json:"publishedBy"`
	PublishedAt string `json:"publishedAt"`
}

type Acknowledgement struct {
	ID              string `json:"id"`
	PolicyVersionID string `json:"policyVersionId"`
	Actor           string `json:"actor"`
	At              string `json:"at"`
	Digest          string `json:"digest"`
}

type LegalReview struct {
	ID       string `json:"id"`
	Decision string `json:"decision"`
	Note     string `json:"note,omitempty"`
	At       string `json:"at"`
	By       string `json:"by"`
}

type LegalTemplate struct {
	ID          string        `json:"id"`
	Kind        string        `json:"kind"`
	Title       string        `json:"title"`
	Body        string        `json:"body"`
	Version     int           `json:"version"`
	MergeFields []string      `json:"mergeFields"`
	Status      string        `json:"status"`
	Reviews     []LegalReview `json:"reviews"`
	CreatedBy   string        `json:"createdBy"`
	CreatedAt   string        `json:"createdAt"`
}

type State struct {
	Version             int64                      `json:"-"`
	Consents            []ConsentRecord            `json:"consents"`
	MediaDeletionEvents []MediaDeletionEvent       `json:"mediaDeletionEvents"`
	Requests            []DataRequest              `json:"dsrRequests"`
	Policies            []PolicyVersion            `json:"policies"`
	Acknowledgements    []Acknowledgement          `json:"acknowledgements"`
	LegalTemplates      []LegalTemplate            `json:"legalTemplates"`
	AccessLog           []AccessEvent              `json:"accessLog"`
	Audit               []AuditEvent               `json:"audit"`
	Operations          map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Consents == nil {
		state.Consents = []ConsentRecord{}
	}
	if state.MediaDeletionEvents == nil {
		state.MediaDeletionEvents = []MediaDeletionEvent{}
	}
	if state.Requests == nil {
		state.Requests = []DataRequest{}
	}
	for i := range state.Requests {
		if state.Requests[i].RequiredExports == nil {
			state.Requests[i].RequiredExports = []string{}
		}
		if state.Requests[i].Exports == nil {
			state.Requests[i].Exports = []DSRExport{}
		}
		if state.Requests[i].Events == nil {
			state.Requests[i].Events = []DSREvent{}
		}
	}
	if state.Policies == nil {
		state.Policies = []PolicyVersion{}
	}
	if state.Acknowledgements == nil {
		state.Acknowledgements = []Acknowledgement{}
	}
	if state.LegalTemplates == nil {
		state.LegalTemplates = []LegalTemplate{}
	}
	for i := range state.LegalTemplates {
		if state.LegalTemplates[i].MergeFields == nil {
			state.LegalTemplates[i].MergeFields = []string{}
		}
		if state.LegalTemplates[i].Reviews == nil {
			state.LegalTemplates[i].Reviews = []LegalReview{}
		}
	}
	if state.AccessLog == nil {
		state.AccessLog = []AccessEvent{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

type Overview struct {
	Consents          []ConsentRecord    `json:"consents"`
	EffectiveConsents []ConsentEffective `json:"effectiveConsents"`
	MediaDeletions    []MediaDeletion    `json:"mediaDeletions"`
	DSRequests        []DataRequest      `json:"dsrRequests"`
	Policies          []PolicyVersion    `json:"policies"`
	Acknowledgements  []Acknowledgement  `json:"acknowledgements"`
	Unacknowledged    []PolicyVersion    `json:"unacknowledged"`
	LegalTemplates    []LegalTemplate    `json:"legalTemplates"`
	AccessCount       int                `json:"accessCount"`
	AuditCount        int                `json:"auditCount"`
}

type ConsentInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	SubjectType   string `json:"subjectType"`
	SubjectID     string `json:"subjectId"`
	Purpose       string `json:"purpose"`
	Scope         string `json:"scope,omitempty"`
	PolicyVersion string `json:"policyVersion"`
	Decision      string `json:"decision"`
	Proof         string `json:"proof,omitempty"`
	ExpiresAt     string `json:"expiresAt,omitempty"`
	MediaIncluded bool   `json:"mediaIncluded"`
}

type DSRInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	Requester        string `json:"requester"`
	RequesterContact string `json:"requesterContact,omitempty"`
	SubjectType      string `json:"subjectType"`
	SubjectID        string `json:"subjectId"`
	Kind             string `json:"kind"`
	Details          string `json:"details"`
	DueAt            string `json:"dueAt,omitempty"`
}

type DSREventInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Action      string `json:"action"`
	Note        string `json:"note,omitempty"`
	ExportName  string `json:"exportName,omitempty"`
}

type MediaCompleteInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

type PolicyInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	PolicyKey   string `json:"policyKey"`
	Title       string `json:"title"`
	Body        string `json:"body"`
	RequiresAck bool   `json:"requiresAck"`
}

type AcknowledgeInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

type LegalInput struct {
	BranchID    string   `json:"branchId"`
	OperationID string   `json:"operationId"`
	Kind        string   `json:"kind"`
	Title       string   `json:"title"`
	Body        string   `json:"body"`
	MergeFields []string `json:"mergeFields,omitempty"`
}

type LegalReviewInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
	Note        string `json:"note,omitempty"`
}

func validSubjectType(v string) bool {
	return v == "guardian" || v == "student" || v == "staff"
}

func validDate(v string) bool {
	if v == "" {
		return true
	}
	if len(v) > 40 {
		return false
	}
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func validLegalKind(v string) bool {
	switch v {
	case "terms", "privacy_notice", "parental_consent", "staff_consent", "offer_letter", "contract", "undertaking", "other":
		return true
	}
	return false
}

func requiredExports(kind string) []string {
	switch kind {
	case "access":
		return []string{"student_record", "consent_history", "attendance_history"}
	case "correction":
		return []string{"correction_form"}
	case "deletion":
		return []string{"retention_check", "deletion_log"}
	}
	return []string{}
}
