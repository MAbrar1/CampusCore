// Package public serves the public website and result lookup (FAM-16:
// Q-01, Q-02, Q-03, Q-04): editable bilingual site pages with publish and
// unpublish, the online admission form with autosave drafts, spam guard and
// document metadata feeding the enquiry intake, the versioned public fee
// disclosure, and privacy-safe result lookup and QR verification with opaque,
// expiring tokens and rate limits. Public responses carry approved public
// fields only and never personal or guardian data.
package public

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead  = "public.read"
	ActionWrite = "public.write"

	PageDraft       = "draft"
	PagePublished   = "published"
	PageUnpublished = "unpublished"
	PageSuperseded  = "superseded"

	DisclosureDraft      = "draft"
	DisclosurePublished  = "published"
	DisclosureSuperseded = "superseded"

	ResultPublished  = "published"
	ResultSuperseded = "superseded"

	CredentialActive  = "active"
	CredentialRevoked = "revoked"

	LeadStageEnquiry = "enquiry"

	// DefaultCacheTTLSeconds is the stated cache window: an unpublished site
	// disappears from caches within five minutes.
	DefaultCacheTTLSeconds = 300
	defaultLookupTTL       = 10 * time.Minute
	defaultDraftTTL        = 24 * time.Hour
	defaultCredentialDays  = 365
	maxLeadDocuments       = 5
	maxLeadDocumentBytes   = 10 << 20
)

var (
	ErrScope      = errors.New("public: tenant and branch are required")
	ErrStore      = errors.New("public: store is not configured")
	ErrInvalid    = errors.New("public: invalid request")
	ErrNotFound   = errors.New("public: not found")
	ErrConflict   = errors.New("public: state changed on another device")
	ErrOpConflict = errors.New("public: operation id was used for another payload")

	uuidPattern     = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	slugPattern     = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,79}$`)
	currencyPattern = regexp.MustCompile(`^[A-Z]{3}$`)
	rollPattern     = regexp.MustCompile(`^[A-Za-z0-9-]{1,40}$`)
	hexPattern      = regexp.MustCompile(`^[0-9a-fA-F]{16,128}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "public rule refused the request"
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

// newToken returns an opaque, unguessable token. Only its hash is stored.
func newToken() string {
	bytes := make([]byte, 24)
	_, _ = rand.Read(bytes)
	return base64.RawURLEncoding.EncodeToString(bytes)
}

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(strings.TrimSpace(token)))
	return hex.EncodeToString(sum[:])
}

func dobHash(tenant, branch, rollNumber, dateOfBirth string) string {
	sum := sha256.Sum256([]byte(strings.Join([]string{
		strings.TrimSpace(tenant), strings.TrimSpace(branch),
		strings.ToLower(strings.TrimSpace(rollNumber)), strings.TrimSpace(dateOfBirth),
	}, "|")))
	return hex.EncodeToString(sum[:])
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validDate(v string) bool {
	if len(v) != 10 {
		return false
	}
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func validCredentialKind(v string) bool {
	switch v {
	case "student_card", "staff_card", "certificate", "other":
		return true
	}
	return false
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

// SiteProfile is the approved public identity of the branch. Unpublishing it
// removes the site from public responses within the stated cache window.
type SiteProfile struct {
	NameEn          string `json:"nameEn"`
	NameUr          string `json:"nameUr"`
	TaglineEn       string `json:"taglineEn"`
	TaglineUr       string `json:"taglineUr"`
	Published       bool   `json:"published"`
	PublishedAt     string `json:"publishedAt,omitempty"`
	UnpublishedAt   string `json:"unpublishedAt,omitempty"`
	CacheTtlSeconds int    `json:"cacheTtlSeconds"`
}

// PageVersion is one editable page version. Publishing a draft supersedes the
// earlier published version of the same slug.
type PageVersion struct {
	ID          string `json:"id"`
	Slug        string `json:"slug"`
	TitleEn     string `json:"titleEn"`
	TitleUr     string `json:"titleUr"`
	BodyEn      string `json:"bodyEn"`
	BodyUr      string `json:"bodyUr"`
	Version     int    `json:"version"`
	Status      string `json:"status"`
	UpdatedAt   string `json:"updatedAt"`
	UpdatedBy   string `json:"updatedBy"`
	PublishedAt string `json:"publishedAt,omitempty"`
	PublishedBy string `json:"publishedBy,omitempty"`
}

// LeadDocument is the metadata of one uploaded admission document.
type LeadDocument struct {
	Name      string `json:"name"`
	MimeType  string `json:"mimeType"`
	SizeBytes int64  `json:"sizeBytes"`
	Checksum  string `json:"checksum"`
}

// AdmissionLead is one online admission submission that feeds the enquiry
// intake. The public response never returns these fields.
type AdmissionLead struct {
	ID            string         `json:"id"`
	Reference     string         `json:"reference"`
	StudentName   string         `json:"studentName"`
	GuardianName  string         `json:"guardianName"`
	GuardianPhone string         `json:"guardianPhone"`
	GuardianEmail string         `json:"guardianEmail,omitempty"`
	ClassApplied  string         `json:"classApplied"`
	Message       string         `json:"message,omitempty"`
	Documents     []LeadDocument `json:"documents"`
	Source        string         `json:"source"`
	Stage         string         `json:"stage"`
	Flagged       bool           `json:"flagged"`
	FlagReason    string         `json:"flagReason,omitempty"`
	SubmittedAt   string         `json:"submittedAt"`
}

// AdmissionDraft is an autosaved form for one family, keyed by token hash.
type AdmissionDraft struct {
	TokenHash     string `json:"tokenHash"`
	StudentName   string `json:"studentName"`
	GuardianName  string `json:"guardianName"`
	GuardianPhone string `json:"guardianPhone"`
	GuardianEmail string `json:"guardianEmail,omitempty"`
	ClassApplied  string `json:"classApplied"`
	Message       string `json:"message,omitempty"`
	UpdatedAt     string `json:"updatedAt"`
	ExpiresAt     string `json:"expiresAt"`
}

// FeeLine is one fee head in integer minor units.
type FeeLine struct {
	Head        string `json:"head"`
	AmountMinor int64  `json:"amountMinor"`
}

// FeeClassRow is one class row of the disclosed fee schedule.
type FeeClassRow struct {
	ClassName string    `json:"className"`
	Items     []FeeLine `json:"items"`
	TotalMinor int64    `json:"totalMinor"`
}

// FeeDisclosure is one version of the public fee schedule tied to an approved
// fee-change reference. Earlier published versions stay in the history.
type FeeDisclosure struct {
	ID            string        `json:"id"`
	Version       int           `json:"version"`
	EffectiveFrom string        `json:"effectiveFrom"`
	Currency      string        `json:"currency"`
	Rows          []FeeClassRow `json:"rows"`
	ApprovalRef   string        `json:"approvalRef"`
	Status        string        `json:"status"`
	CreatedAt     string        `json:"createdAt"`
	CreatedBy     string        `json:"createdBy"`
	PublishedAt   string        `json:"publishedAt,omitempty"`
	PublishedBy   string        `json:"publishedBy,omitempty"`
}

// ResultSubject is one subject mark, scaled by 100 to stay integer.
type ResultSubject struct {
	Name         string `json:"name"`
	MaxMarksX100 int64  `json:"maxMarksX100"`
	MarksX100    int64  `json:"marksX100"`
}

// ResultSheet is a published result for roll-number lookup. The date of birth
// is kept only as a hash and is never returned.
type ResultSheet struct {
	ID             string          `json:"id"`
	Version        int             `json:"version"`
	RollNumber     string          `json:"rollNumber"`
	StudentName    string          `json:"studentName"`
	DateOfBirthHash string         `json:"dateOfBirthHash"`
	Term           string          `json:"term"`
	ClassLabel     string          `json:"classLabel"`
	Subjects       []ResultSubject `json:"subjects"`
	PercentageX100 int64           `json:"percentageX100"`
	Grade          string          `json:"grade"`
	Status         string          `json:"status"`
	PublishedAt    string          `json:"publishedAt"`
	PublishedBy    string          `json:"publishedBy"`
}

// LookupToken is an opaque, expiring result lookup token, stored as a hash.
type LookupToken struct {
	TokenHash string `json:"tokenHash"`
	ResultID  string `json:"resultId"`
	IssuedAt  string `json:"issuedAt"`
	ExpiresAt string `json:"expiresAt"`
}

// PublicCredential is one credential QR that the public page can verify. The
// verify response carries only a minimal valid or invalid status.
type PublicCredential struct {
	ID           string `json:"id"`
	CredRef      string `json:"credRef"`
	Kind         string `json:"kind"`
	TokenHash    string `json:"tokenHash"`
	Status       string `json:"status"`
	IssuedAt     string `json:"issuedAt"`
	IssuedBy     string `json:"issuedBy"`
	ExpiresAt    string `json:"expiresAt"`
	RevokedAt    string `json:"revokedAt,omitempty"`
	RevokedBy    string `json:"revokedBy,omitempty"`
	RevokeReason string `json:"revokeReason,omitempty"`
}

type State struct {
	Version     int64                      `json:"-"`
	Site        SiteProfile                `json:"site"`
	Pages       []PageVersion              `json:"pages"`
	Leads       []AdmissionLead            `json:"leads"`
	Drafts      []AdmissionDraft           `json:"drafts"`
	Disclosures []FeeDisclosure            `json:"disclosures"`
	Results     []ResultSheet              `json:"results"`
	Tokens      []LookupToken              `json:"tokens"`
	Credentials []PublicCredential         `json:"credentials"`
	Audit       []AuditEvent               `json:"audit"`
	Operations  map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Site.CacheTtlSeconds <= 0 {
		state.Site.CacheTtlSeconds = DefaultCacheTTLSeconds
	}
	if state.Pages == nil {
		state.Pages = []PageVersion{}
	}
	if state.Leads == nil {
		state.Leads = []AdmissionLead{}
	}
	for i := range state.Leads {
		if state.Leads[i].Documents == nil {
			state.Leads[i].Documents = []LeadDocument{}
		}
	}
	if state.Drafts == nil {
		state.Drafts = []AdmissionDraft{}
	}
	if state.Disclosures == nil {
		state.Disclosures = []FeeDisclosure{}
	}
	for i := range state.Disclosures {
		for j := range state.Disclosures[i].Rows {
			if state.Disclosures[i].Rows[j].Items == nil {
				state.Disclosures[i].Rows[j].Items = []FeeLine{}
			}
		}
	}
	if state.Results == nil {
		state.Results = []ResultSheet{}
	}
	for i := range state.Results {
		if state.Results[i].Subjects == nil {
			state.Results[i].Subjects = []ResultSubject{}
		}
	}
	if state.Tokens == nil {
		state.Tokens = []LookupToken{}
	}
	if state.Credentials == nil {
		state.Credentials = []PublicCredential{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

// Public views: approved public fields only, never personal or guardian data.
type PublicPage struct {
	Slug        string `json:"slug"`
	TitleEn     string `json:"titleEn"`
	TitleUr     string `json:"titleUr"`
	BodyEn      string `json:"bodyEn"`
	BodyUr      string `json:"bodyUr"`
	Version     int    `json:"version"`
	PublishedAt string `json:"publishedAt"`
}

type PublicFeeDisclosure struct {
	Version       int           `json:"version"`
	EffectiveFrom string        `json:"effectiveFrom"`
	Currency      string        `json:"currency"`
	Rows          []FeeClassRow `json:"rows"`
	PublishedAt   string        `json:"publishedAt"`
}

type PublicSite struct {
	Published       bool                 `json:"published"`
	CacheTtlSeconds int                  `json:"cacheTtlSeconds"`
	NameEn          string               `json:"nameEn,omitempty"`
	NameUr          string               `json:"nameUr,omitempty"`
	TaglineEn       string               `json:"taglineEn,omitempty"`
	TaglineUr       string               `json:"taglineUr,omitempty"`
	Pages           []PublicPage         `json:"pages"`
	FeeDisclosure   *PublicFeeDisclosure `json:"feeDisclosure"`
}

type ResultView struct {
	RollNumber     string          `json:"rollNumber"`
	StudentName    string          `json:"studentName"`
	ClassLabel     string          `json:"classLabel"`
	Term           string          `json:"term"`
	Subjects       []ResultSubject `json:"subjects"`
	PercentageX100 int64           `json:"percentageX100"`
	Grade          string          `json:"grade"`
	PublishedAt    string          `json:"publishedAt"`
}

type VerifyStatus struct {
	Valid  bool   `json:"valid"`
	Status string `json:"status"`
	Kind   string `json:"kind,omitempty"`
}

type LookupTokenView struct {
	Token     string `json:"token"`
	ExpiresAt string `json:"expiresAt"`
}

type AdmissionReceipt struct {
	Reference string `json:"reference"`
	Status    string `json:"status"`
}

type AdmissionDraftView struct {
	DraftToken string `json:"draftToken"`
	SavedAt    string `json:"savedAt"`
}

type CredentialView struct {
	ID           string `json:"id"`
	CredRef      string `json:"credRef"`
	Kind         string `json:"kind"`
	Status       string `json:"status"`
	IssuedAt     string `json:"issuedAt"`
	IssuedBy     string `json:"issuedBy"`
	ExpiresAt    string `json:"expiresAt"`
	RevokedAt    string `json:"revokedAt,omitempty"`
	RevokedBy    string `json:"revokedBy,omitempty"`
	RevokeReason string `json:"revokeReason,omitempty"`
}

type CredentialIssued struct {
	CredentialView
	VerifyToken string `json:"verifyToken"`
}

func credentialView(cred PublicCredential) CredentialView {
	return CredentialView{
		ID: cred.ID, CredRef: cred.CredRef, Kind: cred.Kind, Status: cred.Status,
		IssuedAt: cred.IssuedAt, IssuedBy: cred.IssuedBy, ExpiresAt: cred.ExpiresAt,
		RevokedAt: cred.RevokedAt, RevokedBy: cred.RevokedBy, RevokeReason: cred.RevokeReason,
	}
}

func resultView(sheet ResultSheet) ResultView {
	return ResultView{
		RollNumber: sheet.RollNumber, StudentName: sheet.StudentName, ClassLabel: sheet.ClassLabel,
		Term: sheet.Term, Subjects: sheet.Subjects, PercentageX100: sheet.PercentageX100,
		Grade: sheet.Grade, PublishedAt: sheet.PublishedAt,
	}
}

// Overview is the staff management view of the public website and growth data.
type Overview struct {
	Site        SiteProfile        `json:"site"`
	Pages       []PageVersion      `json:"pages"`
	Leads       []AdmissionLead    `json:"leads"`
	Disclosures []FeeDisclosure    `json:"disclosures"`
	Results     []ResultView       `json:"results"`
	Credentials []CredentialView   `json:"credentials"`
	GeneratedAt string             `json:"generatedAt"`
	AuditCount  int                `json:"auditCount"`
}

type SiteInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	NameEn      string `json:"nameEn"`
	NameUr      string `json:"nameUr,omitempty"`
	TaglineEn   string `json:"taglineEn,omitempty"`
	TaglineUr   string `json:"taglineUr,omitempty"`
}

type UnpublishInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Reason      string `json:"reason"`
}

type PageInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Slug        string `json:"slug"`
	TitleEn     string `json:"titleEn"`
	TitleUr     string `json:"titleUr,omitempty"`
	BodyEn      string `json:"bodyEn"`
	BodyUr      string `json:"bodyUr,omitempty"`
}

type PageActionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

type AdmissionDraftInput struct {
	StudentName   string `json:"studentName"`
	GuardianName  string `json:"guardianName"`
	GuardianPhone string `json:"guardianPhone"`
	GuardianEmail string `json:"guardianEmail,omitempty"`
	ClassApplied  string `json:"classApplied"`
	Message       string `json:"message,omitempty"`
}

type AdmissionInput struct {
	StudentName   string         `json:"studentName"`
	GuardianName  string         `json:"guardianName"`
	GuardianPhone string         `json:"guardianPhone"`
	GuardianEmail string         `json:"guardianEmail,omitempty"`
	ClassApplied  string         `json:"classApplied"`
	Message       string         `json:"message,omitempty"`
	Documents     []LeadDocument `json:"documents,omitempty"`
	Website       string         `json:"website,omitempty"`
	ElapsedMs     int64          `json:"elapsedMs"`
	DraftToken    string         `json:"draftToken,omitempty"`
}

type FeeDisclosureInput struct {
	BranchID      string        `json:"branchId"`
	OperationID   string        `json:"operationId"`
	EffectiveFrom string        `json:"effectiveFrom"`
	Currency      string        `json:"currency"`
	ApprovalRef   string        `json:"approvalRef"`
	Rows          []FeeClassRow `json:"rows"`
}

type ResultInput struct {
	BranchID    string          `json:"branchId"`
	OperationID string          `json:"operationId"`
	RollNumber  string          `json:"rollNumber"`
	DateOfBirth string          `json:"dateOfBirth"`
	StudentName string          `json:"studentName"`
	Term        string          `json:"term"`
	ClassLabel  string          `json:"classLabel"`
	Subjects    []ResultSubject `json:"subjects"`
}

type CredentialInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	CredRef       string `json:"credRef"`
	Kind          string `json:"kind"`
	ExpiresInDays int    `json:"expiresInDays,omitempty"`
}
