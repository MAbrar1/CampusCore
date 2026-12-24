// Package academics serves the academics family (FAM-03): class diary and
// homework (E-01), grading and board presets (E-03), and template-driven report
// cards with deterministic totals, grades, ranks and QR verification (E-04).
package academics

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	dateLayout = "2006-01-02"

	statusPresent = "present"
	statusExempt  = "exempt"
	statusAbsent  = "absent"

	scalePercentage = "percentage"
	scaleGPA        = "gpa"
)

var (
	ErrScope             = errors.New("academics: tenant and branch are required")
	ErrStore             = errors.New("academics: store is not configured")
	ErrInvalid           = errors.New("academics: invalid request")
	ErrNotFound          = errors.New("academics: not found")
	ErrConflict          = errors.New("academics: state changed on another device")
	ErrOperationConflict = errors.New("academics: operation id was used for another payload")
	ErrWorkflow          = errors.New("academics: report card workflow transition is not allowed")
	ErrParentSession     = errors.New("academics: parent session is missing, expired or invalid")
	ErrParentScope       = errors.New("academics: child is outside the guardian scope")
)

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func newToken() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	return hex.EncodeToString(bytes)
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// GradeBand maps a minimum percentage (stored x100, 0..10000) to a grade and
// grade point average (stored x100, for example 4.00 = 400).
type GradeBand struct {
	Grade          string `json:"grade"`
	MinPercentX100 int    `json:"minPercentX100"`
	GpaX100        int    `json:"gpaX100"`
}

// GradingPreset is a board preset supplied by the server. Schools may apply it
// as-is or edit the bands, and the edit is saved per branch.
type GradingPreset struct {
	Code  string      `json:"code"`
	Label string      `json:"label"`
	Scale string      `json:"scale"`
	Bands []GradeBand `json:"bands"`
}

// GradingConfig is the branch's active grading scheme.
type GradingConfig struct {
	Preset    string      `json:"preset"`
	Scale     string      `json:"scale"`
	Bands     []GradeBand `json:"bands"`
	UpdatedBy string      `json:"updatedBy,omitempty"`
	UpdatedAt time.Time   `json:"updatedAt,omitempty"`
}

// GradingView is returned by the grading routes: the active scheme plus every
// available preset so the client can preview a switch before saving it.
type GradingView struct {
	Config  GradingConfig   `json:"config"`
	Presets []GradingPreset `json:"presets"`
}

// GradingInput saves a preset or custom scale. OperationID makes an offline
// save replay safely.
type GradingInput struct {
	BranchID    string
	Preset      string
	Scale       string
	Bands       []GradeBand
	OperationID string
}

// PreviewInput previews a grade for a percentage or a marks pair.
type PreviewInput struct {
	BranchID       string
	PercentageX100 int
	MarksX100      *int
	MaxMarksX100   *int
}

// GradePreview is the preview result and the scheme that produced it.
type GradePreview struct {
	PercentageX100 int    `json:"percentageX100"`
	Grade          string `json:"grade"`
	GpaX100        int    `json:"gpaX100"`
	Preset         string `json:"preset"`
	Scale          string `json:"scale"`
}

// DiaryRead records that one child has read a diary post. A repeated read for
// the same child is ignored, so read tracking stays append-only per child.
type DiaryRead struct {
	StudentID string    `json:"studentId"`
	ReadAt    time.Time `json:"readAt"`
	ReadBy    string    `json:"readBy,omitempty"`
}

// DiaryEntry is one class diary or homework post (E-01).
type DiaryEntry struct {
	ID           string      `json:"id"`
	ClassLabel   string      `json:"classLabel"`
	Subject      string      `json:"subject"`
	Title        string      `json:"title"`
	Body         string      `json:"body"`
	DueDate      string      `json:"dueDate,omitempty"`
	Attachments  []string    `json:"attachments"`
	VoiceNoteRef string      `json:"voiceNoteRef,omitempty"`
	PostedBy     string      `json:"postedBy"`
	PostedAt     time.Time   `json:"postedAt"`
	OperationID  string      `json:"operationId"`
	Reads        []DiaryRead `json:"reads"`
}

// DiaryReadInput marks one child's read receipt.
type DiaryReadInput struct {
	BranchID    string
	StudentID   string
	OperationID string
}

// HomeworkLoadWarning is emitted when one class has more homework due on one
// day than the daily limit.
type HomeworkLoadWarning struct {
	ClassLabel string `json:"classLabel"`
	DueDate    string `json:"dueDate"`
	Count      int    `json:"count"`
	Limit      int    `json:"limit"`
	Message    string `json:"message"`
}

// DiaryPage is the diary list plus daily homework-load warnings.
type DiaryPage struct {
	Items        []DiaryEntry          `json:"items"`
	LoadWarnings []HomeworkLoadWarning `json:"loadWarnings"`
}

// DiaryReminder is one due or overdue diary post for the reminder list.
type DiaryReminder struct {
	ID           string `json:"id"`
	ClassLabel   string `json:"classLabel"`
	Subject      string `json:"subject"`
	Title        string `json:"title"`
	DueDate      string `json:"dueDate"`
	DaysUntilDue int    `json:"daysUntilDue"`
	Overdue      bool   `json:"overdue"`
	ReadCount    int    `json:"readCount"`
}

// DiaryInput is the payload for POST /v1/academics/diary. An offline retry
// sends the same OperationID and receives the already stored entry.
type DiaryInput struct {
	BranchID     string
	ClassLabel   string
	Subject      string
	Title        string
	Body         string
	DueDate      string
	Attachments  []string
	VoiceNoteRef string
	OperationID  string
}

// ComponentInput is one weighted assessment component inside a subject.
type ComponentInput struct {
	Name          string `json:"name"`
	WeightPercent int    `json:"weightPercent"`
	MaxMarksX100  int    `json:"maxMarksX100"`
	MarksX100     int    `json:"marksX100"`
	Status        string `json:"status"`
	Reason        string `json:"reason"`
}

// SubjectInput is one subject line on a report card. Status "exempt" or
// "absent" needs an approved reason and is excluded from totals instead of
// being counted as zero.
type SubjectInput struct {
	Name         string           `json:"name"`
	MaxMarksX100 int              `json:"maxMarksX100"`
	MarksX100    int              `json:"marksX100"`
	Status       string           `json:"status"`
	Reason       string           `json:"reason"`
	Components   []ComponentInput `json:"components"`
}

// StudentInput is one learner's marks and remarks in a report card batch.
type StudentInput struct {
	StudentID         string         `json:"studentId"`
	StudentName       string         `json:"studentName"`
	RollNumber        string         `json:"rollNumber"`
	AttendancePresent int            `json:"attendancePresent"`
	AttendanceTotal   int            `json:"attendanceTotal"`
	Remarks           string         `json:"remarks"`
	Subjects          []SubjectInput `json:"subjects"`
}

// GenerateInput publishes report cards for one class and term.
type GenerateInput struct {
	BranchID    string
	Term        string
	ClassLabel  string
	Template    string
	OperationID string
	Students    []StudentInput
}

// ComponentResult is a computed component line.
type ComponentResult struct {
	Name           string `json:"name"`
	WeightPercent  int    `json:"weightPercent"`
	MarksX100      int    `json:"marksX100"`
	MaxMarksX100   int    `json:"maxMarksX100"`
	PercentageX100 int    `json:"percentageX100"`
	Status         string `json:"status"`
	Reason         string `json:"reason,omitempty"`
}

// SubjectResult is a computed subject line.
type SubjectResult struct {
	Name           string            `json:"name"`
	MarksX100      int               `json:"marksX100"`
	MaxMarksX100   int               `json:"maxMarksX100"`
	PercentageX100 int               `json:"percentageX100"`
	Grade          string            `json:"grade"`
	GpaX100        int               `json:"gpaX100"`
	Status         string            `json:"status"`
	Reason         string            `json:"reason,omitempty"`
	Components     []ComponentResult `json:"components,omitempty"`
}

// ReportCard is a versioned report card snapshot. Drafts and revisions move
// through moderation, approval and publication; only a published snapshot has
// a signed verification token and can answer a QR check.
type ReportCard struct {
	ID                    string          `json:"id"`
	OperationID           string          `json:"operationId"`
	Term                  string          `json:"term"`
	ClassLabel            string          `json:"classLabel"`
	Template              string          `json:"template"`
	StudentID             string          `json:"studentId"`
	StudentName           string          `json:"studentName"`
	RollNumber            string          `json:"rollNumber"`
	Subjects              []SubjectResult `json:"subjects"`
	TotalMarksX100        int             `json:"totalMarksX100"`
	MaxMarksX100          int             `json:"maxMarksX100"`
	PercentageX100        int             `json:"percentageX100"`
	Grade                 string          `json:"grade"`
	GpaX100               int             `json:"gpaX100"`
	Rank                  int             `json:"rank"`
	AttendancePresent     int             `json:"attendancePresent"`
	AttendanceTotal       int             `json:"attendanceTotal"`
	Remarks               string          `json:"remarks"`
	Status                string          `json:"status"`
	Version               int             `json:"version"`
	Reason                string          `json:"reason,omitempty"`
	RevisionOf            string          `json:"revisionOf,omitempty"`
	SubmittedBy           string          `json:"submittedBy,omitempty"`
	SubmittedAt           *time.Time      `json:"submittedAt,omitempty"`
	ModeratedBy           string          `json:"moderatedBy,omitempty"`
	ModeratedAt           *time.Time      `json:"moderatedAt,omitempty"`
	ApprovedBy            string          `json:"approvedBy,omitempty"`
	ApprovedAt            *time.Time      `json:"approvedAt,omitempty"`
	PublishedBy           string          `json:"publishedBy,omitempty"`
	PublishedAt           *time.Time      `json:"publishedAt,omitempty"`
	VerificationToken     string          `json:"verificationToken,omitempty"`
	QrPayload             string          `json:"qrPayload,omitempty"`
	VerificationExpiresAt *time.Time      `json:"verificationExpiresAt,omitempty"`
	IssuedAt              time.Time       `json:"issuedAt"`
	IssuedBy              string          `json:"issuedBy"`
}

// Verification is the minimal public result of scanning a report card QR.
type Verification struct {
	Valid          bool       `json:"valid"`
	ReportCardID   string     `json:"reportCardId"`
	StudentName    string     `json:"studentName"`
	ClassLabel     string     `json:"classLabel"`
	Term           string     `json:"term"`
	Grade          string     `json:"grade"`
	PercentageX100 int        `json:"percentageX100"`
	IssuedAt       time.Time  `json:"issuedAt"`
	ExpiresAt      *time.Time `json:"expiresAt,omitempty"`
}

// OperationRecord makes offline retries idempotent per operation id.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

// AuditEvent is one append-only state change record.
type AuditEvent struct {
	Action string    `json:"action"`
	Actor  string    `json:"actor"`
	At     time.Time `json:"at"`
	Detail string    `json:"detail,omitempty"`
}

// State is the branch-scoped academics document.
type State struct {
	Version         int64                      `json:"-"`
	Grading         GradingConfig              `json:"grading"`
	Diary           []DiaryEntry               `json:"diary"`
	ReportCards     []ReportCard               `json:"reportCards"`
	VerificationKey string                     `json:"verificationKey,omitempty"`
	Operations      map[string]OperationRecord `json:"operations"`
	Audit           []AuditEvent               `json:"audit"`
}

func bandsOf(items ...GradeBand) []GradeBand { return items }

func pakistaniBands() []GradeBand {
	return bandsOf(
		GradeBand{Grade: "A+", MinPercentX100: 9000, GpaX100: 400},
		GradeBand{Grade: "A", MinPercentX100: 8000, GpaX100: 370},
		GradeBand{Grade: "B", MinPercentX100: 7000, GpaX100: 330},
		GradeBand{Grade: "C", MinPercentX100: 6000, GpaX100: 300},
		GradeBand{Grade: "D", MinPercentX100: 5000, GpaX100: 250},
		GradeBand{Grade: "E", MinPercentX100: 4000, GpaX100: 200},
		GradeBand{Grade: "F", MinPercentX100: 0, GpaX100: 0},
	)
}

// Presets returns the supported board presets. The custom entry is a marker;
// a custom scale must supply its own bands.
func Presets() []GradingPreset {
	return []GradingPreset{
		{Code: "federal", Label: "Federal Board", Scale: scalePercentage, Bands: pakistaniBands()},
		{Code: "punjab", Label: "Punjab Board", Scale: scalePercentage, Bands: pakistaniBands()},
		{Code: "sindh", Label: "Sindh Board", Scale: scalePercentage, Bands: pakistaniBands()},
		{Code: "kp", Label: "Khyber Pakhtunkhwa Board", Scale: scalePercentage, Bands: pakistaniBands()},
		{
			Code: "cambridge", Label: "Cambridge", Scale: scalePercentage,
			Bands: bandsOf(
				GradeBand{Grade: "A*", MinPercentX100: 9000, GpaX100: 400},
				GradeBand{Grade: "A", MinPercentX100: 8000, GpaX100: 370},
				GradeBand{Grade: "B", MinPercentX100: 7000, GpaX100: 330},
				GradeBand{Grade: "C", MinPercentX100: 6000, GpaX100: 300},
				GradeBand{Grade: "D", MinPercentX100: 5000, GpaX100: 250},
				GradeBand{Grade: "E", MinPercentX100: 4000, GpaX100: 200},
				GradeBand{Grade: "U", MinPercentX100: 0, GpaX100: 0},
			),
		},
		{
			Code: "aga_khan", Label: "Aga Khan", Scale: scaleGPA,
			Bands: bandsOf(
				GradeBand{Grade: "A", MinPercentX100: 8500, GpaX100: 400},
				GradeBand{Grade: "A-", MinPercentX100: 8000, GpaX100: 370},
				GradeBand{Grade: "B+", MinPercentX100: 7500, GpaX100: 340},
				GradeBand{Grade: "B", MinPercentX100: 7000, GpaX100: 300},
				GradeBand{Grade: "C+", MinPercentX100: 6500, GpaX100: 270},
				GradeBand{Grade: "C", MinPercentX100: 6000, GpaX100: 240},
				GradeBand{Grade: "D", MinPercentX100: 5000, GpaX100: 200},
				GradeBand{Grade: "F", MinPercentX100: 0, GpaX100: 0},
			),
		},
		{Code: "custom", Label: "Custom scale", Scale: scalePercentage, Bands: []GradeBand{}},
	}
}

func cloneBands(in []GradeBand) []GradeBand {
	return append([]GradeBand(nil), in...)
}

func presetByCode(code string) (GradingPreset, bool) {
	code = strings.ToLower(strings.TrimSpace(code))
	for _, preset := range Presets() {
		if preset.Code == code {
			return preset, true
		}
	}
	return GradingPreset{}, false
}

// DefaultGrading is used until a branch saves its own scheme.
func DefaultGrading() GradingConfig {
	preset, _ := presetByCode("punjab")
	return GradingConfig{Preset: preset.Code, Scale: preset.Scale, Bands: cloneBands(preset.Bands)}
}

func ensureGrading(state *State) {
	if state == nil {
		return
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if len(state.Grading.Bands) == 0 {
		state.Grading = DefaultGrading()
	}
}

// validateGrading normalises a scheme and its bands. Bands are sorted from the
// highest minimum percentage to the lowest and must cover 0%.
func validateGrading(presetCode, scale string, bands []GradeBand) (GradingConfig, error) {
	code := strings.ToLower(strings.TrimSpace(presetCode))
	if code == "" {
		code = "punjab"
	}
	preset, known := presetByCode(code)
	if !known {
		return GradingConfig{}, fmt.Errorf("%w: unknown grading preset", ErrInvalid)
	}
	scale = strings.ToLower(strings.TrimSpace(scale))
	if scale == "" {
		scale = preset.Scale
	}
	if scale != scalePercentage && scale != scaleGPA {
		return GradingConfig{}, fmt.Errorf("%w: scale must be percentage or gpa", ErrInvalid)
	}
	if len(bands) == 0 {
		if code == "custom" {
			return GradingConfig{}, fmt.Errorf("%w: a custom scale needs at least one band", ErrInvalid)
		}
		bands = cloneBands(preset.Bands)
	}
	out := make([]GradeBand, 0, len(bands))
	for _, band := range bands {
		grade := strings.TrimSpace(band.Grade)
		if grade == "" || len(grade) > 20 {
			return GradingConfig{}, fmt.Errorf("%w: every band needs a grade of 20 characters or fewer", ErrInvalid)
		}
		if band.MinPercentX100 < 0 || band.MinPercentX100 > 10000 {
			return GradingConfig{}, fmt.Errorf("%w: band minimum percentage must be between 0 and 100", ErrInvalid)
		}
		if band.GpaX100 < 0 || band.GpaX100 > 1000 {
			return GradingConfig{}, fmt.Errorf("%w: band GPA must be between 0 and 10", ErrInvalid)
		}
		out = append(out, GradeBand{Grade: grade, MinPercentX100: band.MinPercentX100, GpaX100: band.GpaX100})
	}
	if len(out) > 20 {
		return GradingConfig{}, fmt.Errorf("%w: at most 20 bands are supported", ErrInvalid)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].MinPercentX100 > out[j].MinPercentX100 })
	seenGrades := map[string]bool{}
	for i, band := range out {
		key := strings.ToLower(band.Grade)
		if seenGrades[key] {
			return GradingConfig{}, fmt.Errorf("%w: grade labels must be unique", ErrInvalid)
		}
		seenGrades[key] = true
		if i > 0 && out[i-1].MinPercentX100 == band.MinPercentX100 {
			return GradingConfig{}, fmt.Errorf("%w: band minimum percentages must be distinct", ErrInvalid)
		}
	}
	if out[len(out)-1].MinPercentX100 != 0 {
		return GradingConfig{}, fmt.Errorf("%w: the lowest band must start at 0 percent", ErrInvalid)
	}
	return GradingConfig{Preset: code, Scale: scale, Bands: out}, nil
}

func gradeFor(config GradingConfig, percentageX100 int) GradeBand {
	for _, band := range config.Bands {
		if percentageX100 >= band.MinPercentX100 {
			return band
		}
	}
	if len(config.Bands) > 0 {
		return config.Bands[len(config.Bands)-1]
	}
	return GradeBand{Grade: "F", GpaX100: 0}
}

// roundHalfUp divides non-negative numerator by positive denominator and rounds
// exact halves up. All report card percentages use this same integer rule, so
// desktop, mobile and PDF output cannot drift.
func roundHalfUp(numerator, denominator int64) int64 {
	if denominator <= 0 {
		return 0
	}
	if numerator < 0 {
		return -roundHalfUp(-numerator, denominator)
	}
	return (2*numerator + denominator) / (2 * denominator)
}

func percentageX100(marksX100, maxMarksX100 int) int {
	if maxMarksX100 <= 0 {
		return 0
	}
	return int(roundHalfUp(int64(marksX100)*10000, int64(maxMarksX100)))
}

func normalizeStatus(raw string) (string, error) {
	status := strings.ToLower(strings.TrimSpace(raw))
	if status == "" {
		status = statusPresent
	}
	if status != statusPresent && status != statusExempt && status != statusAbsent {
		return "", fmt.Errorf("%w: status must be present, exempt or absent", ErrInvalid)
	}
	return status, nil
}

func normalizeDiaryInput(in DiaryInput) (DiaryInput, error) {
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	in.Subject = strings.TrimSpace(in.Subject)
	in.Title = strings.TrimSpace(in.Title)
	in.Body = strings.TrimSpace(in.Body)
	in.DueDate = strings.TrimSpace(in.DueDate)
	in.VoiceNoteRef = strings.TrimSpace(in.VoiceNoteRef)
	in.OperationID = strings.TrimSpace(in.OperationID)
	if in.ClassLabel == "" || len(in.ClassLabel) > 100 {
		return DiaryInput{}, fmt.Errorf("%w: classLabel is required", ErrInvalid)
	}
	if in.Subject == "" || len(in.Subject) > 100 {
		return DiaryInput{}, fmt.Errorf("%w: subject is required", ErrInvalid)
	}
	if in.Title == "" || len(in.Title) > 200 {
		return DiaryInput{}, fmt.Errorf("%w: title is required", ErrInvalid)
	}
	if len(in.Body) > 4000 {
		return DiaryInput{}, fmt.Errorf("%w: body must be 4000 characters or fewer", ErrInvalid)
	}
	if in.DueDate != "" {
		if _, err := time.Parse(dateLayout, in.DueDate); err != nil {
			return DiaryInput{}, fmt.Errorf("%w: dueDate must be YYYY-MM-DD", ErrInvalid)
		}
	}
	if in.OperationID == "" || len(in.OperationID) > 200 {
		return DiaryInput{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	if len(in.VoiceNoteRef) > 500 {
		return DiaryInput{}, fmt.Errorf("%w: voiceNoteRef is too long", ErrInvalid)
	}
	if len(in.Attachments) > 10 {
		return DiaryInput{}, fmt.Errorf("%w: at most 10 attachments are supported", ErrInvalid)
	}
	for i, item := range in.Attachments {
		trimmed := strings.TrimSpace(item)
		if trimmed == "" || len(trimmed) > 500 {
			return DiaryInput{}, fmt.Errorf("%w: attachment reference is invalid", ErrInvalid)
		}
		in.Attachments[i] = trimmed
	}
	if in.Attachments == nil {
		in.Attachments = []string{}
	}
	return in, nil
}

func diaryHash(in DiaryInput) string {
	return hashOf(struct {
		ClassLabel   string   `json:"classLabel"`
		Subject      string   `json:"subject"`
		Title        string   `json:"title"`
		Body         string   `json:"body"`
		DueDate      string   `json:"dueDate"`
		Attachments  []string `json:"attachments"`
		VoiceNoteRef string   `json:"voiceNoteRef"`
	}{in.ClassLabel, in.Subject, in.Title, in.Body, in.DueDate, in.Attachments, in.VoiceNoteRef})
}

func gradingHash(config GradingConfig) string {
	return hashOf(struct {
		Preset string      `json:"preset"`
		Scale  string      `json:"scale"`
		Bands  []GradeBand `json:"bands"`
	}{config.Preset, config.Scale, config.Bands})
}

func reportHash(in GenerateInput) string {
	normalized := GenerateInput{
		BranchID: in.BranchID, Term: in.Term, ClassLabel: in.ClassLabel,
		Template: in.Template, OperationID: in.OperationID, Students: in.Students,
	}
	return hashOf(normalized)
}

func cloneDiary(in []DiaryEntry) []DiaryEntry {
	out := make([]DiaryEntry, len(in))
	for i, entry := range in {
		out[i] = entry
		out[i].Attachments = append([]string{}, entry.Attachments...)
		out[i].Reads = append([]DiaryRead{}, entry.Reads...)
	}
	return out
}

func cloneReportCards(in []ReportCard) []ReportCard {
	out := make([]ReportCard, len(in))
	for i, card := range in {
		out[i] = card
		out[i].Subjects = make([]SubjectResult, len(card.Subjects))
		for j, subject := range card.Subjects {
			out[i].Subjects[j] = subject
			out[i].Subjects[j].Components = append([]ComponentResult(nil), subject.Components...)
		}
	}
	return out
}

func cloneState(in State) State {
	out := in
	out.Grading = in.Grading
	out.Grading.Bands = cloneBands(in.Grading.Bands)
	out.Diary = cloneDiary(in.Diary)
	out.ReportCards = cloneReportCards(in.ReportCards)
	out.Operations = make(map[string]OperationRecord, len(in.Operations))
	for k, v := range in.Operations {
		out.Operations[k] = v
	}
	out.Audit = append([]AuditEvent(nil), in.Audit...)
	return out
}
