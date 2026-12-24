// Student and family records (DAY-01, B-01 to B-04).
//
// One learner record carries a legal name, a call name and an Urdu name. The
// call and Urdu names are display choices; the legal name is the stored identity
// and is never replaced by a display rule. Any name change is a review request,
// never a silent write, and a stale revision from a second device raises a
// conflict instead of overwriting the first edit.
package students

import (
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

var (
	ErrScope           = errors.New("students: tenant, branch and actor are required")
	ErrStudent         = errors.New("students: invalid student")
	ErrGuardian        = errors.New("students: invalid guardian")
	ErrPlacement       = errors.New("students: invalid class, section or roll number")
	ErrIdentity        = errors.New("students: invalid identity change")
	ErrConflict        = errors.New("students: identity edit conflict")
	ErrReviewNotFound  = errors.New("students: identity change not found")
	ErrAlreadyDecided  = errors.New("students: identity change already decided")
	ErrSelfReview      = errors.New("students: the requester cannot approve the change")
	ErrStore           = errors.New("students: store is not configured")
	ErrNotFound        = errors.New("students: student not found")
	ErrGuardianMissing = errors.New("students: guardian not found")
)

const (
	StatePending  = "pending"
	StateApproved = "approved"
	StateRejected = "rejected"
)

// ChangeKind names the part of a guardian record that a change touches.
type ChangeKind string

const (
	ChangePickup  ChangeKind = "pickup"
	ChangeContact ChangeKind = "contact"
	ChangeMedical ChangeKind = "medical"
	ChangeResults ChangeKind = "results"
	ChangeFees    ChangeKind = "fees"
)

// GuardianRights is the per-guardian rights matrix (B-02).
type GuardianRights struct {
	Fees          bool   `json:"fees"`
	Results       bool   `json:"results"`
	Pickup        bool   `json:"pickup"`
	EmergencyCall bool   `json:"emergencyCall"`
	Custody       bool   `json:"custody"`
	Medical       bool   `json:"medical"`
	Consent       bool   `json:"consent"`
	Notes         string `json:"notes,omitempty"`
}

// CanApproveChange applies the rights matrix. A change of pickup or contact
// needs the matching flag, and custody changes additionally need custody.
func (r GuardianRights) CanApproveChange(kind ChangeKind) bool {
	switch kind {
	case ChangePickup:
		return r.Pickup && r.Custody
	case ChangeContact:
		return r.EmergencyCall && r.Consent
	case ChangeMedical:
		return r.Medical || r.Custody
	case ChangeResults:
		return r.Results
	case ChangeFees:
		return r.Fees
	default:
		return false
	}
}

// Guardian is one guardian linked to a student.
type Guardian struct {
	ID           string         `json:"id"`
	DisplayName  string         `json:"displayName"`
	PhoneE164    string         `json:"phoneE164,omitempty"`
	Relationship string         `json:"relationship"`
	IsPrimary    bool           `json:"isPrimary"`
	Rights       GuardianRights `json:"rights"`
}

// DisplayRule chooses which stored name a report or card prints.
type DisplayRule string

const (
	DisplayLegal DisplayRule = "legal"
	DisplayCall  DisplayRule = "call"
	DisplayUrdu  DisplayRule = "urdu"
)

// Student is one learner and their guardians.
type Student struct {
	ID              string     `json:"id"`
	TenantID        string     `json:"tenantId"`
	BranchID        string     `json:"branchId"`
	AdmissionNumber string     `json:"admissionNumber"`
	LegalName       string     `json:"legalName"`
	CallName        string     `json:"callName,omitempty"`
	UrduName        string     `json:"urduName,omitempty"`
	AcademicYear    string     `json:"academicYear,omitempty"`
	ClassLabel      string     `json:"classLabel,omitempty"`
	SectionLabel    string     `json:"sectionLabel,omitempty"`
	RollNumber      string     `json:"rollNumber,omitempty"`
	Status          string     `json:"status"`
	ProfileRevision int64      `json:"profileRevision"`
	Guardians       []Guardian `json:"guardians"`
}

// DisplayName returns the configured display name. It never changes the stored
// legal name, and it falls back to the legal name when the chosen name is empty.
func (s Student) DisplayName(rule DisplayRule) string {
	switch rule {
	case DisplayCall:
		if strings.TrimSpace(s.CallName) != "" {
			return strings.TrimSpace(s.CallName)
		}
	case DisplayUrdu:
		if strings.TrimSpace(s.UrduName) != "" {
			return strings.TrimSpace(s.UrduName)
		}
	}
	return strings.TrimSpace(s.LegalName)
}

// StudentInput creates a learner and their guardians in one call.
type StudentInput struct {
	AdmissionNumber string
	LegalName       string
	CallName        string
	UrduName        string
	AcademicYear    string
	ClassLabel      string
	SectionLabel    string
	RollNumber      string
	Guardians       []GuardianInput
}

// GuardianInput adds one guardian to a learner.
type GuardianInput struct {
	DisplayName  string
	PhoneE164    string
	Relationship string
	IsPrimary    bool
	Rights       GuardianRights
}

// IdentityChangeInput asks for a reviewed name change. A nil field means
// "keep the current value".
type IdentityChangeInput struct {
	BaseRevision int64
	LegalName    *string
	CallName     *string
	UrduName     *string
	Reason       string
}

// IdentityChange is one reviewed identity edit. It is pending until a second
// person decides it.
type IdentityChange struct {
	ID             string     `json:"id"`
	TenantID       string     `json:"tenantId"`
	BranchID       string     `json:"branchId"`
	StudentID      string     `json:"studentId"`
	BaseRevision   int64      `json:"baseRevision"`
	LegalName      *string    `json:"legalName,omitempty"`
	CallName       *string    `json:"callName,omitempty"`
	UrduName       *string    `json:"urduName,omitempty"`
	Reason         string     `json:"reason"`
	RequestedBy    string     `json:"requestedBy"`
	RequestedAt    time.Time  `json:"requestedAt"`
	State          string     `json:"state"`
	DecidedBy      string     `json:"decidedBy,omitempty"`
	DecisionReason string     `json:"decisionReason,omitempty"`
	DecidedAt      *time.Time `json:"decidedAt,omitempty"`
}

// ConflictError says why an identity edit could not be accepted. A second
// device editing the same base revision, or an earlier review still pending,
// lands here, never in a silent merge.
type ConflictError struct {
	StudentID       string
	BaseRevision    int64
	CurrentRevision int64
	PendingRequest  string
	Reason          string
}

func (e *ConflictError) Error() string {
	if e == nil {
		return ErrConflict.Error()
	}
	return fmt.Sprintf("%s: student %s at revision %d, edit based on %d (%s)",
		ErrConflict, e.StudentID, e.CurrentRevision, e.BaseRevision, e.Reason)
}

func (e *ConflictError) Unwrap() error { return ErrConflict }

var rollNumberPattern = regexp.MustCompile(`^[0-9]{1,6}$`)
var phonePattern = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)
var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func normalizeStudentInput(in StudentInput) (StudentInput, error) {
	in.AdmissionNumber = strings.TrimSpace(in.AdmissionNumber)
	in.LegalName = strings.TrimSpace(in.LegalName)
	in.CallName = strings.TrimSpace(in.CallName)
	in.UrduName = strings.TrimSpace(in.UrduName)
	in.AcademicYear = strings.TrimSpace(in.AcademicYear)
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	in.SectionLabel = strings.TrimSpace(in.SectionLabel)
	in.RollNumber = strings.TrimSpace(in.RollNumber)
	if in.AdmissionNumber == "" || len(in.AdmissionNumber) > 40 {
		return in, fmt.Errorf("%w: admission number is required", ErrStudent)
	}
	if in.LegalName == "" {
		return in, fmt.Errorf("%w: legal name is required", ErrStudent)
	}
	if err := validatePlacement(in.ClassLabel, in.SectionLabel, in.RollNumber); err != nil {
		return in, err
	}
	if err := validateGuardians(in.Guardians); err != nil {
		return in, err
	}
	return in, nil
}

func validatePlacement(classLabel, section, roll string) error {
	classLabel = strings.TrimSpace(classLabel)
	section = strings.TrimSpace(section)
	roll = strings.TrimSpace(roll)
	if classLabel == "" && section == "" && roll == "" {
		return nil
	}
	if classLabel == "" || section == "" || roll == "" {
		return fmt.Errorf("%w: class, section and roll number are all required", ErrPlacement)
	}
	if len(classLabel) > 32 || len(section) > 32 {
		return fmt.Errorf("%w: class and section must be 32 characters or fewer", ErrPlacement)
	}
	if !rollNumberPattern.MatchString(roll) {
		return fmt.Errorf("%w: roll number must be 1 to 6 digits", ErrPlacement)
	}
	return nil
}

func validateGuardians(guardians []GuardianInput) error {
	primary := 0
	seen := map[string]bool{}
	for i := range guardians {
		g := &guardians[i]
		g.DisplayName = strings.TrimSpace(g.DisplayName)
		g.PhoneE164 = strings.TrimSpace(g.PhoneE164)
		g.Relationship = strings.TrimSpace(g.Relationship)
		if g.DisplayName == "" || g.Relationship == "" {
			return fmt.Errorf("%w: a guardian needs a name and a relationship", ErrGuardian)
		}
		if g.PhoneE164 != "" && !phonePattern.MatchString(g.PhoneE164) {
			return fmt.Errorf("%w: phone must be E.164, for example +923001234567", ErrGuardian)
		}
		key := g.DisplayName + "|" + g.PhoneE164 + "|" + g.Relationship
		if seen[key] {
			return fmt.Errorf("%w: the same guardian appears twice", ErrGuardian)
		}
		seen[key] = true
		if g.IsPrimary {
			primary++
		}
	}
	if primary > 1 {
		return fmt.Errorf("%w: only one guardian may be primary", ErrGuardian)
	}
	return nil
}

func normalizeGuardianInput(in GuardianInput) (GuardianInput, error) {
	all := []GuardianInput{in}
	if err := validateGuardians(all); err != nil {
		return in, err
	}
	return all[0], nil
}

// validateProposedNames checks a reviewed change. Empty legal name is refused;
// call and Urdu names may be cleared.
func validateProposedNames(legal, call, urdu *string) error {
	if legal != nil && strings.TrimSpace(*legal) == "" {
		return fmt.Errorf("%w: legal name cannot be empty", ErrIdentity)
	}
	return nil
}

func sameOptional(a *string, current string) bool {
	if a == nil {
		return true
	}
	return strings.TrimSpace(*a) == strings.TrimSpace(current)
}
