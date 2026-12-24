// Package admissions implements the Module A admissions pipeline (FAM-01,
// A-01 to A-05): enquiry capture, stage pipeline, score merit list, instant fee
// quote, admission pack configuration and family linking.
package admissions

import (
	"errors"
	"strings"
	"time"
)

var (
	ErrStore             = errors.New("admissions: store is not configured")
	ErrScope             = errors.New("admissions: tenant, branch and actor are required")
	ErrInvalid           = errors.New("admissions: invalid input")
	ErrNotFound          = errors.New("admissions: record not found")
	ErrDuplicatePhone    = errors.New("admissions: duplicate guardian phone")
	ErrStageSkip         = errors.New("admissions: mandatory stage skipped")
	ErrReason            = errors.New("admissions: a reason is required")
	ErrConflict          = errors.New("admissions: record changed on another device")
	ErrOperationConflict = errors.New("admissions: operation id reused with different data")
	ErrNoFeePlan         = errors.New("admissions: no fee plan for this class")
	ErrFamily            = errors.New("admissions: invalid family")
)

// DuplicatePhoneError names the enquiries that already use the guardian phone,
// so the client can ask the user to link the existing family before any second
// record is created.
type DuplicatePhoneError struct {
	Phone    string
	Existing []Enquiry
}

func (e *DuplicatePhoneError) Error() string {
	refs := make([]string, 0, len(e.Existing))
	for _, x := range e.Existing {
		if strings.TrimSpace(x.Reference) != "" {
			refs = append(refs, x.Reference)
		}
	}
	return "admissions: guardian phone is already used by " + strings.Join(refs, ", ")
}

func (e *DuplicatePhoneError) Unwrap() error { return ErrDuplicatePhone }

// Enquiry sources (A-01). A source is required so the front desk knows where
// the lead came from.
const (
	SourceWalkIn   = "walk_in"
	SourcePhone    = "phone"
	SourceWhatsApp = "whatsapp"
	SourceQRPoster = "qr_poster"
	SourceWeb      = "web"
)

var validSources = map[string]bool{
	SourceWalkIn: true, SourcePhone: true, SourceWhatsApp: true,
	SourceQRPoster: true, SourceWeb: true,
}

// stageSLAHours is the time a lead may stay in each open stage before it is
// overdue (A-02). Lost leads are never nudged.
var stageSLAHours = map[string]int{
	StageEnquiry: 24, StageTest: 72, StageResult: 48, StageAdmission: 48, StageFeePaid: 24,
}

// Pipeline stages (A-02). Forward moves must take one stage at a time; lost
// can be entered from any open stage with a reason.
const (
	StageEnquiry   = "enquiry"
	StageTest      = "test"
	StageResult    = "result"
	StageAdmission = "admission"
	StageFeePaid   = "fee_paid"
	StageLost      = "lost"
)

var stageOrder = []string{StageEnquiry, StageTest, StageResult, StageAdmission, StageFeePaid}

func stageIndex(stage string) int {
	for i, s := range stageOrder {
		if s == stage {
			return i
		}
	}
	return -1
}

// Enquiry is one admission lead. GuardianCNIC is never stored: only its hash.
type Enquiry struct {
	ID               string     `json:"id"`
	Reference        string     `json:"reference"`
	TenantID         string     `json:"tenantId"`
	BranchID         string     `json:"branchId"`
	ChildName        string     `json:"childName"`
	ChildNameUrdu    string     `json:"childNameUrdu,omitempty"`
	PreviousSchool   string     `json:"previousSchool,omitempty"`
	GuardianName     string     `json:"guardianName"`
	GuardianPhone    string     `json:"guardianPhone"`
	GuardianCNICHash string     `json:"guardianCnicHash,omitempty"`
	Source           string     `json:"source"`
	OwnerUserID      string     `json:"ownerUserId"`
	ClassLabel       string     `json:"classLabel"`
	AcademicYear     string     `json:"academicYear,omitempty"`
	Stage            string     `json:"stage"`
	Notes            string     `json:"notes,omitempty"`
	FamilyID         string     `json:"familyId,omitempty"`
	LostReason       string     `json:"lostReason,omitempty"`
	FollowUpAt       *time.Time `json:"followUpAt,omitempty"`
	FollowUpNote     string     `json:"followUpNote,omitempty"`
	StageEnteredAt   time.Time  `json:"stageEnteredAt"`
	ReturnToken      string     `json:"-"`
	Revision         int64      `json:"revision"`
	OperationID      string     `json:"operationId,omitempty"`
	OperationHash    string     `json:"-"`
	CreatedBy        string     `json:"createdBy"`
	CreatedAt        time.Time  `json:"createdAt"`
	UpdatedAt        time.Time  `json:"updatedAt"`
}

// EnquiryInput is the create body. GuardianCnic is hashed before storage.
type EnquiryInput struct {
	BranchID       string `json:"branchId"`
	ChildName      string `json:"childName"`
	ChildNameUrdu  string `json:"childNameUrdu"`
	PreviousSchool string `json:"previousSchool"`
	GuardianName   string `json:"guardianName"`
	GuardianPhone  string `json:"guardianPhone"`
	GuardianCnic   string `json:"guardianCnic"`
	Source         string `json:"source"`
	OwnerUserID    string `json:"ownerUserId"`
	ClassLabel     string `json:"classLabel"`
	AcademicYear   string `json:"academicYear"`
	Notes          string `json:"notes"`
	FamilyID       string `json:"familyId"`
	OperationID    string `json:"operationId"`
}

// StageEvent is one append-only stage history row.
type StageEvent struct {
	ID          string    `json:"id"`
	EnquiryID   string    `json:"enquiryId"`
	FromStage   string    `json:"fromStage"`
	ToStage     string    `json:"toStage"`
	Reason      string    `json:"reason"`
	ActorUserID string    `json:"actorUserId"`
	OccurredAt  time.Time `json:"occurredAt"`
}

// ScoreEntry is one append-only test or interview score. Two devices entering
// the same applicant create two separate rows.
type ScoreEntry struct {
	ID          string    `json:"id"`
	EnquiryID   string    `json:"enquiryId"`
	Kind        string    `json:"kind"`
	ScoreX100   int       `json:"scoreX100"`
	DeviceID    string    `json:"deviceId"`
	EnteredBy   string    `json:"enteredBy"`
	OperationID string    `json:"operationId,omitempty"`
	EnteredAt   time.Time `json:"enteredAt"`
}

// MeritRow is a deterministic row of the merit list.
type MeritRow struct {
	EnquiryID        string `json:"enquiryId"`
	Reference        string `json:"reference"`
	ChildName        string `json:"childName"`
	ClassLabel       string `json:"classLabel"`
	TestAvgX100      int    `json:"testAvgX100"`
	InterviewAvgX100 int    `json:"interviewAvgX100"`
	TotalX100        int    `json:"totalX100"`
	Entries          int    `json:"entries"`
	Blind            bool   `json:"blind,omitempty"`
}

// FamilyGuardian is the shared guardian record of a family.
type FamilyGuardian struct {
	DisplayName  string `json:"displayName"`
	PhoneE164    string `json:"phoneE164"`
	CNICHash     string `json:"cnicHash,omitempty"`
	Relationship string `json:"relationship"`
}

// Family groups sibling applications so guardian data is entered once.
type Family struct {
	ID        string           `json:"id"`
	TenantID  string           `json:"tenantId"`
	BranchID  string           `json:"branchId"`
	Name      string           `json:"name"`
	PhoneE164 string           `json:"phoneE164"`
	CNICHash  string           `json:"cnicHash,omitempty"`
	Address   string           `json:"address,omitempty"`
	Guardians []FamilyGuardian `json:"guardians"`
	CreatedBy string           `json:"createdBy"`
	CreatedAt time.Time        `json:"createdAt"`
}

// FamilyInput creates a shared family record.
type FamilyInput struct {
	BranchID     string           `json:"branchId"`
	Name         string           `json:"name"`
	PhoneE164    string           `json:"phoneE164"`
	GuardianCnic string           `json:"guardianCnic"`
	Address      string           `json:"address"`
	Guardians    []FamilyGuardian `json:"guardians"`
}

// FamilyMatch is a suggested existing family with the reason it matched.
type FamilyMatch struct {
	Family  Family   `json:"family"`
	Reasons []string `json:"reasons"`
	Score   int      `json:"score"`
}

// FeePlan mirrors one live school.fee_plans row for a class group.
type FeePlan struct {
	ID          string `json:"id"`
	TenantID    string `json:"-"`
	BranchID    string `json:"-"`
	Name        string `json:"name"`
	ClassLabel  string `json:"classLabel"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Frequency   string `json:"frequency"`
}

// QuoteLine is one fee head in a quote.
type QuoteLine struct {
	Name        string `json:"name"`
	Frequency   string `json:"frequency"`
	AmountMinor int64  `json:"amountMinor"`
}

// Quote is the instant class-wise fee quote (A-03).
type Quote struct {
	ClassLabel          string      `json:"classLabel"`
	Currency            string      `json:"currency"`
	Lines               []QuoteLine `json:"lines"`
	MonthlyMinor        int64       `json:"monthlyMinor"`
	OneTimeMinor        int64       `json:"oneTimeMinor"`
	DiscountPercent     int         `json:"discountPercent"`
	DiscountMinor       int64       `json:"discountMinor"`
	PayableMonthlyMinor int64       `json:"payableMonthlyMinor"`
	PayableOneTimeMinor int64       `json:"payableOneTimeMinor"`
	WhatsAppText        string      `json:"whatsappText"`
	GeneratedAt         time.Time   `json:"generatedAt"`
}

// PackItem is one book or uniform line.
type PackItem struct {
	Name     string `json:"name"`
	Quantity int    `json:"quantity"`
	Note     string `json:"note,omitempty"`
}

// PackConfig is the configurable admission pack per class group (A-04).
type PackConfig struct {
	ClassLabel     string     `json:"classLabel"`
	FormPriceMinor int64      `json:"formPriceMinor"`
	Currency       string     `json:"currency"`
	Books          []PackItem `json:"books"`
	Uniforms       []PackItem `json:"uniforms"`
	UpdatedBy      string     `json:"updatedBy,omitempty"`
	UpdatedAt      time.Time  `json:"updatedAt,omitempty"`
}

// AdmissionPack is the printable pack: an admission order, book list, uniform
// list and admission form with checklist, declaration and configurable price.
type AdmissionPack struct {
	EnquiryID          string     `json:"enquiryId,omitempty"`
	Reference          string     `json:"reference,omitempty"`
	ChildName          string     `json:"childName,omitempty"`
	ChildNameUrdu      string     `json:"childNameUrdu,omitempty"`
	PreviousSchool     string     `json:"previousSchool,omitempty"`
	GuardianName       string     `json:"guardianName,omitempty"`
	ClassLabel         string     `json:"classLabel"`
	AcademicYear       string     `json:"academicYear,omitempty"`
	FormPriceMinor     int64      `json:"formPriceMinor"`
	Currency           string     `json:"currency"`
	Books              []PackItem `json:"books"`
	Uniforms           []PackItem `json:"uniforms"`
	DocumentsChecklist []string   `json:"documentsChecklist"`
	Declaration        string     `json:"declaration"`
	OrderText          string     `json:"orderText"`
	ReturnToken        string     `json:"returnToken,omitempty"`
	TrackingPayload    string     `json:"trackingPayload,omitempty"`
}

// FollowUpInput sets or clears the follow-up time and note for a lead.
type FollowUpInput struct {
	FollowUpAt *time.Time `json:"followUpAt"`
	Note       string     `json:"note"`
}

// Reminder is one stage-SLA or follow-up nudge for a lead (A-02).
type Reminder struct {
	EnquiryID      string     `json:"enquiryId"`
	Reference      string     `json:"reference"`
	ChildName      string     `json:"childName"`
	ClassLabel     string     `json:"classLabel"`
	Stage          string     `json:"stage"`
	StageEnteredAt time.Time  `json:"stageEnteredAt"`
	DueAt          time.Time  `json:"dueAt"`
	Overdue        bool       `json:"overdue"`
	OverdueMinutes int        `json:"overdueMinutes"`
	Reason         string     `json:"reason"`
	Message        string     `json:"message"`
	FollowUpAt     *time.Time `json:"followUpAt,omitempty"`
	FollowUpNote   string     `json:"followUpNote,omitempty"`
}
