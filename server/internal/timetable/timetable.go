// Package timetable serves the timetable and academic calendar family
// (FAM-04): assessment cycle planner (E-05), timetable builder and conflict
// checks (E-07), and academic calendar with teaching-day counts and ICS
// subscription (E-08).
package timetable

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	dateLayout = "2006-01-02"
	timeLayout = "15:04"

	kindHoliday  = "holiday"
	kindClosure  = "closure"
	kindExam     = "exam"
	kindEvent    = "event"
	kindWeekly   = "weekly"
	kindMonthly  = "monthly"
	kindMidTerm  = "mid_term"
	kindAnnual   = "annual"
	noticeAssess = "assessment"
	noticeClosed = "closure"
)

var (
	ErrScope             = errors.New("timetable: tenant and branch are required")
	ErrStore             = errors.New("timetable: store is not configured")
	ErrInvalid           = errors.New("timetable: invalid request")
	ErrNotFound          = errors.New("timetable: not found")
	ErrConflict          = errors.New("timetable: state changed on another device")
	ErrOperationConflict = errors.New("timetable: operation id was used for another payload")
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

// ClashError carries human-readable conflicts and a stable problem code.
type ClashError struct {
	Code      string
	Conflicts []Conflict
}

func (e *ClashError) Error() string {
	if e == nil || len(e.Conflicts) == 0 {
		return "conflicts block publication"
	}
	parts := make([]string, 0, len(e.Conflicts))
	for _, conflict := range e.Conflicts {
		parts = append(parts, conflict.Message)
	}
	return strings.Join(parts, "; ")
}

// Conflict explains why a timetable, datesheet or calendar was refused.
type Conflict struct {
	Type     string   `json:"type"`
	Day      int      `json:"day,omitempty"`
	Period   int      `json:"period,omitempty"`
	Date     string   `json:"date,omitempty"`
	Message  string   `json:"message"`
	EntryIDs []string `json:"entryIds,omitempty"`
}

// Period is one teaching period in the bell schedule.
type Period struct {
	Number int    `json:"number"`
	Label  string `json:"label"`
	Start  string `json:"start"`
	End    string `json:"end"`
}

// Slot identifies one day and period.
type Slot struct {
	Day    int `json:"day"`
	Period int `json:"period"`
}

// TeacherConstraint limits a teacher's weekly periods and marks unavailable slots.
type TeacherConstraint struct {
	TeacherID         string `json:"teacherId"`
	MaxPeriodsPerWeek int    `json:"maxPeriodsPerWeek,omitempty"`
	Unavailable       []Slot `json:"unavailable"`
}

// TimetableEntry occupies one period, or two adjacent periods when doublePeriod is true.
type TimetableEntry struct {
	ID           string `json:"id"`
	ClassLabel   string `json:"classLabel"`
	SectionLabel string `json:"sectionLabel,omitempty"`
	Subject      string `json:"subject"`
	TeacherID    string `json:"teacherId"`
	Room         string `json:"room"`
	Day          int    `json:"day"`
	Period       int    `json:"period"`
	DoublePeriod bool   `json:"doublePeriod"`
}

// Timetable is the branch bell schedule and its published entries.
type Timetable struct {
	Days               []int               `json:"days"`
	Periods            []Period            `json:"periods"`
	Entries            []TimetableEntry    `json:"entries"`
	TeacherConstraints []TeacherConstraint `json:"teacherConstraints"`
	Published          bool                `json:"published"`
	PublishedVersion   int                 `json:"publishedVersion"`
	PublishedAt        *time.Time          `json:"publishedAt,omitempty"`
	PublishedBy        string              `json:"publishedBy,omitempty"`
}

// TimetableDayLoad is one teacher's load on one day.
type TimetableDayLoad struct {
	Day     int `json:"day"`
	Periods int `json:"periods"`
}

// TeacherLoad is a teacher's weekly timetable load.
type TeacherLoad struct {
	TeacherID         string             `json:"teacherId"`
	WeeklyPeriods     int                `json:"weeklyPeriods"`
	MaxPeriodsPerWeek int                `json:"maxPeriodsPerWeek,omitempty"`
	Days              []TimetableDayLoad `json:"days"`
}

// TimetableView is returned by the timetable read and publish routes.
type TimetableView struct {
	Days               []int               `json:"days"`
	Periods            []Period            `json:"periods"`
	Entries            []TimetableEntry    `json:"entries"`
	TeacherConstraints []TeacherConstraint `json:"teacherConstraints"`
	Published          bool                `json:"published"`
	PublishedVersion   int                 `json:"publishedVersion"`
	PublishedAt        *time.Time          `json:"publishedAt,omitempty"`
	PublishedBy        string              `json:"publishedBy,omitempty"`
	Conflicts          []Conflict          `json:"conflicts"`
	Loads              []TeacherLoad       `json:"loads"`
}

// PublishInput publishes a conflict-free timetable.
type PublishInput struct {
	OperationID        string
	Days               []int
	Periods            []Period
	Entries            []TimetableEntry
	TeacherConstraints []TeacherConstraint
}

// Timings holds regular, Friday and Ramadan school hours.
type Timings struct {
	RegularStart string `json:"regularStart"`
	RegularEnd   string `json:"regularEnd"`
	FridayStart  string `json:"fridayStart"`
	FridayEnd    string `json:"fridayEnd"`
	RamadanStart string `json:"ramadanStart"`
	RamadanEnd   string `json:"ramadanEnd"`
}

// RamadanWindow is the date range for Ramadan timings.
type RamadanWindow struct {
	StartDate string `json:"startDate,omitempty"`
	EndDate   string `json:"endDate,omitempty"`
}

// Term is one academic term.
type Term struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
}

// CalendarEvent is a holiday, closure, exam or school event.
type CalendarEvent struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Kind      string `json:"kind"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate,omitempty"`
	StartTime string `json:"startTime,omitempty"`
	EndTime   string `json:"endTime,omitempty"`
	Details   string `json:"details,omitempty"`
}

// Calendar is the branch academic calendar document.
type Calendar struct {
	Terms       []Term          `json:"terms"`
	Events      []CalendarEvent `json:"events"`
	Timings     Timings         `json:"timings"`
	Ramadan     RamadanWindow   `json:"ramadan"`
	WorkingDays []int           `json:"workingDays"`
	UpdatedBy   string          `json:"updatedBy,omitempty"`
	UpdatedAt   time.Time       `json:"updatedAt,omitempty"`
}

// NoticeDraft is a parent notice prepared by an assessment or closure action.
// Dispatch through the communication family is a separate step.
type NoticeDraft struct {
	ID         string    `json:"id"`
	Kind       string    `json:"kind"`
	Title      string    `json:"title"`
	BodyEn     string    `json:"bodyEn"`
	BodyUr     string    `json:"bodyUr"`
	CreatedAt  time.Time `json:"createdAt"`
	ClassLabel string    `json:"classLabel,omitempty"`
	CycleID    string    `json:"cycleId,omitempty"`
	EventID    string    `json:"eventId,omitempty"`
}

// CalendarView is returned by the calendar routes.
type CalendarView struct {
	Calendar       Calendar      `json:"calendar"`
	SubscribeToken string        `json:"subscribeToken,omitempty"`
	SubscribePath  string        `json:"subscribePath,omitempty"`
	Conflicts      []Conflict    `json:"conflicts"`
	NoticeDrafts   []NoticeDraft `json:"noticeDrafts"`
}

// CalendarInput saves the academic calendar.
type CalendarInput struct {
	OperationID string
	Calendar    Calendar
}

// TeachingDays is the result of the teaching-day counter.
type TeachingDays struct {
	From         string `json:"from"`
	To           string `json:"to"`
	TotalDays    int    `json:"totalDays"`
	TeachingDays int    `json:"teachingDays"`
	Holidays     int    `json:"holidays"`
	WorkingDays  []int  `json:"workingDays"`
}

// TimingWindow is the effective school timing for one date.
type TimingWindow struct {
	Date        string `json:"date"`
	Kind        string `json:"kind"`
	Start       string `json:"start"`
	End         string `json:"end"`
	TeachingDay bool   `json:"teachingDay"`
}

// SyllabusRange is a syllabus scope for one class and subject.
type SyllabusRange struct {
	ClassLabel string `json:"classLabel"`
	Subject    string `json:"subject"`
	Range      string `json:"range"`
}

// ExamPaper is one paper on an assessment datesheet.
type ExamPaper struct {
	Date       string `json:"date"`
	StartTime  string `json:"startTime"`
	EndTime    string `json:"endTime"`
	ClassLabel string `json:"classLabel"`
	Subject    string `json:"subject"`
	TeacherID  string `json:"teacherId"`
	Room       string `json:"room"`
}

// AssessmentCycle is one weekly, monthly, mid-term or annual assessment plan.
type AssessmentCycle struct {
	ID            string          `json:"id"`
	Title         string          `json:"title"`
	Kind          string          `json:"kind"`
	Term          string          `json:"term"`
	StartDate     string          `json:"startDate"`
	EndDate       string          `json:"endDate"`
	WeightPercent int             `json:"weightPercent"`
	Syllabus      []SyllabusRange `json:"syllabus"`
	Papers        []ExamPaper     `json:"papers"`
}

// TermWeight is the total assessment weight in one term.
type TermWeight struct {
	Term          string `json:"term"`
	WeightPercent int    `json:"weightPercent"`
}

// AssessmentTeacherLoad is one teacher's exam load.
type AssessmentTeacherLoad struct {
	TeacherID    string   `json:"teacherId"`
	Papers       int      `json:"papers"`
	TotalMinutes int      `json:"totalMinutes"`
	Dates        []string `json:"dates"`
}

// AssessmentView is returned by the assessment routes.
type AssessmentView struct {
	Items            []AssessmentCycle       `json:"items"`
	TermWeights      []TermWeight            `json:"termWeights"`
	TeacherLoads     []AssessmentTeacherLoad `json:"teacherLoads"`
	NoticeDrafts     []NoticeDraft           `json:"noticeDrafts"`
	NoticeDispatches []NoticeDispatchSummary `json:"noticeDispatches,omitempty"`
}

// AssessmentsInput saves the full assessment planner for a branch.
type AssessmentsInput struct {
	OperationID string
	Cycles      []AssessmentCycle
}

// ClosureInput records a closure alert with an automatic parent notice draft.
type ClosureInput struct {
	OperationID string
	Date        string
	Reason      string
}

// ClosureResult is returned after a closure alert is recorded.
type ClosureResult struct {
	Event            CalendarEvent           `json:"event"`
	NoticeDraft      NoticeDraft             `json:"noticeDraft"`
	Calendar         CalendarView            `json:"calendar"`
	NoticeDispatches []NoticeDispatchSummary `json:"noticeDispatches,omitempty"`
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

// State is the branch-scoped timetable document.
type State struct {
	Version       int64                      `json:"-"`
	Timetable     Timetable                  `json:"timetable"`
	Calendar      Calendar                   `json:"calendar"`
	Assessments   []AssessmentCycle          `json:"assessments"`
	NoticeDrafts  []NoticeDraft              `json:"noticeDrafts"`
	CalendarToken string                     `json:"calendarToken,omitempty"`
	Operations    map[string]OperationRecord `json:"operations"`
	Audit         []AuditEvent               `json:"audit"`
}

func defaultTimetable() Timetable {
	return Timetable{
		Days: []int{1, 2, 3, 4, 5, 6},
		Periods: []Period{
			{Number: 1, Label: "Period 1", Start: "08:00", End: "08:40"},
			{Number: 2, Label: "Period 2", Start: "08:45", End: "09:25"},
			{Number: 3, Label: "Period 3", Start: "09:30", End: "10:10"},
			{Number: 4, Label: "Period 4", Start: "10:30", End: "11:10"},
			{Number: 5, Label: "Period 5", Start: "11:15", End: "11:55"},
			{Number: 6, Label: "Period 6", Start: "12:00", End: "12:40"},
		},
		Entries:            []TimetableEntry{},
		TeacherConstraints: []TeacherConstraint{},
	}
}

func defaultTimings() Timings {
	return Timings{
		RegularStart: "08:00", RegularEnd: "14:00",
		FridayStart: "08:00", FridayEnd: "12:00",
		RamadanStart: "08:30", RamadanEnd: "13:00",
	}
}

func defaultCalendar() Calendar {
	return Calendar{
		Terms:       []Term{},
		Events:      []CalendarEvent{},
		Timings:     defaultTimings(),
		WorkingDays: []int{1, 2, 3, 4, 5, 6},
	}
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if len(state.Timetable.Days) == 0 && len(state.Timetable.Periods) == 0 {
		state.Timetable = defaultTimetable()
	} else {
		if len(state.Timetable.Days) == 0 {
			state.Timetable.Days = []int{1, 2, 3, 4, 5, 6}
		}
		if state.Timetable.Entries == nil {
			state.Timetable.Entries = []TimetableEntry{}
		}
		if state.Timetable.TeacherConstraints == nil {
			state.Timetable.TeacherConstraints = []TeacherConstraint{}
		}
		for i := range state.Timetable.TeacherConstraints {
			if state.Timetable.TeacherConstraints[i].Unavailable == nil {
				state.Timetable.TeacherConstraints[i].Unavailable = []Slot{}
			}
		}
	}
	if len(state.Calendar.WorkingDays) == 0 && state.Calendar.Timings == (Timings{}) {
		state.Calendar = defaultCalendar()
	} else {
		if len(state.Calendar.WorkingDays) == 0 {
			state.Calendar.WorkingDays = []int{1, 2, 3, 4, 5, 6}
		}
		if state.Calendar.Timings == (Timings{}) {
			state.Calendar.Timings = defaultTimings()
		}
		if state.Calendar.Terms == nil {
			state.Calendar.Terms = []Term{}
		}
		if state.Calendar.Events == nil {
			state.Calendar.Events = []CalendarEvent{}
		}
	}
	if state.Assessments == nil {
		state.Assessments = []AssessmentCycle{}
	}
	if state.NoticeDrafts == nil {
		state.NoticeDrafts = []NoticeDraft{}
	}
}

func cloneState(in State) State {
	raw, _ := json.Marshal(in)
	var out State
	_ = json.Unmarshal(raw, &out)
	out.Version = in.Version
	ensureState(&out)
	return out
}

func validTime(value string) bool {
	if len(value) != 5 {
		return false
	}
	_, err := time.Parse(timeLayout, value)
	return err == nil
}

func validDate(value string) bool {
	if len(value) != 10 {
		return false
	}
	_, err := time.Parse(dateLayout, value)
	return err == nil
}

func parseDate(value string) (time.Time, error) {
	return time.Parse(dateLayout, value)
}

func dayNumber(t time.Time) int {
	if t.Weekday() == time.Sunday {
		return 7
	}
	return int(t.Weekday())
}

func containsInt(items []int, want int) bool {
	for _, item := range items {
		if item == want {
			return true
		}
	}
	return false
}

func normalizeDays(days []int) ([]int, error) {
	if len(days) == 0 {
		days = []int{1, 2, 3, 4, 5, 6}
	}
	seen := map[int]bool{}
	out := make([]int, 0, len(days))
	for _, day := range days {
		if day < 1 || day > 7 {
			return nil, fmt.Errorf("%w: days must be between 1 (Monday) and 7 (Sunday)", ErrInvalid)
		}
		if !seen[day] {
			seen[day] = true
			out = append(out, day)
		}
	}
	sort.Ints(out)
	return out, nil
}

func normalizePeriods(periods []Period) ([]Period, error) {
	if len(periods) == 0 {
		return nil, fmt.Errorf("%w: at least one period is required", ErrInvalid)
	}
	if len(periods) > 20 {
		return nil, fmt.Errorf("%w: at most 20 periods are supported", ErrInvalid)
	}
	seen := map[int]bool{}
	out := make([]Period, 0, len(periods))
	for _, period := range periods {
		period.Label = strings.TrimSpace(period.Label)
		period.Start = strings.TrimSpace(period.Start)
		period.End = strings.TrimSpace(period.End)
		if period.Number < 1 || period.Number > 20 || seen[period.Number] {
			return nil, fmt.Errorf("%w: period numbers must be unique between 1 and 20", ErrInvalid)
		}
		seen[period.Number] = true
		if period.Label == "" {
			period.Label = fmt.Sprintf("Period %d", period.Number)
		}
		if len(period.Label) > 100 {
			return nil, fmt.Errorf("%w: period label is too long", ErrInvalid)
		}
		if !validTime(period.Start) || !validTime(period.End) || period.Start >= period.End {
			return nil, fmt.Errorf("%w: period %d needs a valid start and end time (HH:MM)", ErrInvalid, period.Number)
		}
		out = append(out, period)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Number < out[j].Number })
	return out, nil
}

func normalizeTeacherConstraints(in []TeacherConstraint, days []int, periodNumbers map[int]bool) ([]TeacherConstraint, error) {
	if len(in) > 200 {
		return nil, fmt.Errorf("%w: too many teacher constraints", ErrInvalid)
	}
	seen := map[string]bool{}
	out := make([]TeacherConstraint, 0, len(in))
	for _, constraint := range in {
		constraint.TeacherID = strings.TrimSpace(constraint.TeacherID)
		if constraint.TeacherID == "" || len(constraint.TeacherID) > 100 {
			return nil, fmt.Errorf("%w: teacherId is required on every constraint", ErrInvalid)
		}
		if seen[constraint.TeacherID] {
			return nil, fmt.Errorf("%w: duplicate teacher constraint for %s", ErrInvalid, constraint.TeacherID)
		}
		seen[constraint.TeacherID] = true
		if constraint.MaxPeriodsPerWeek < 0 || constraint.MaxPeriodsPerWeek > 100 {
			return nil, fmt.Errorf("%w: maxPeriodsPerWeek must be between 0 and 100", ErrInvalid)
		}
		if constraint.Unavailable == nil {
			constraint.Unavailable = []Slot{}
		}
		if len(constraint.Unavailable) > 100 {
			return nil, fmt.Errorf("%w: too many unavailable slots for %s", ErrInvalid, constraint.TeacherID)
		}
		for _, slot := range constraint.Unavailable {
			if !containsInt(days, slot.Day) || !periodNumbers[slot.Period] {
				return nil, fmt.Errorf("%w: unavailable slot for %s is outside the timetable grid", ErrInvalid, constraint.TeacherID)
			}
		}
		out = append(out, constraint)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].TeacherID < out[j].TeacherID })
	return out, nil
}

func normalizeEntries(in []TimetableEntry, days []int, periodNumbers map[int]bool) ([]TimetableEntry, error) {
	if len(in) > 2000 {
		return nil, fmt.Errorf("%w: at most 2000 timetable entries are supported", ErrInvalid)
	}
	out := make([]TimetableEntry, 0, len(in))
	for _, entry := range in {
		entry.ID = strings.TrimSpace(entry.ID)
		entry.ClassLabel = strings.TrimSpace(entry.ClassLabel)
		entry.SectionLabel = strings.TrimSpace(entry.SectionLabel)
		entry.Subject = strings.TrimSpace(entry.Subject)
		entry.TeacherID = strings.TrimSpace(entry.TeacherID)
		entry.Room = strings.TrimSpace(entry.Room)
		if entry.ClassLabel == "" || len(entry.ClassLabel) > 100 {
			return nil, fmt.Errorf("%w: every entry needs a classLabel", ErrInvalid)
		}
		if entry.Subject == "" || len(entry.Subject) > 100 {
			return nil, fmt.Errorf("%w: every entry needs a subject", ErrInvalid)
		}
		if entry.TeacherID == "" || len(entry.TeacherID) > 100 {
			return nil, fmt.Errorf("%w: every entry needs a teacherId", ErrInvalid)
		}
		if entry.Room == "" || len(entry.Room) > 100 {
			return nil, fmt.Errorf("%w: every entry needs a room", ErrInvalid)
		}
		if !containsInt(days, entry.Day) {
			return nil, fmt.Errorf("%w: entry day %d is outside the timetable days", ErrInvalid, entry.Day)
		}
		if !periodNumbers[entry.Period] {
			return nil, fmt.Errorf("%w: entry period %d does not exist", ErrInvalid, entry.Period)
		}
		if entry.DoublePeriod && !periodNumbers[entry.Period+1] {
			return nil, fmt.Errorf("%w: a double period at period %d needs the next period", ErrInvalid, entry.Period)
		}
		out = append(out, entry)
	}
	return out, nil
}

func classKey(entry TimetableEntry) string {
	return strings.ToLower(strings.TrimSpace(entry.ClassLabel)) + "|" + strings.ToLower(strings.TrimSpace(entry.SectionLabel))
}

func classDisplay(entry TimetableEntry) string {
	if strings.TrimSpace(entry.SectionLabel) == "" {
		return entry.ClassLabel
	}
	return entry.ClassLabel + " " + entry.SectionLabel
}

// TimetableConflicts lists teacher, room and class double-booking, unavailable
// teacher slots and weekly load-limit breaches.
func TimetableConflicts(tt Timetable) []Conflict {
	constraints := map[string]TeacherConstraint{}
	for _, constraint := range tt.TeacherConstraints {
		constraints[strings.TrimSpace(constraint.TeacherID)] = constraint
	}
	unavailable := map[string]bool{}
	for _, constraint := range tt.TeacherConstraints {
		for _, slot := range constraint.Unavailable {
			unavailable[fmt.Sprintf("%s|%d|%d", strings.TrimSpace(constraint.TeacherID), slot.Day, slot.Period)] = true
		}
	}
	seenMessages := map[string]bool{}
	conflicts := []Conflict{}
	add := func(conflict Conflict) {
		key := conflict.Type + "|" + conflict.Message + "|" + strconv.Itoa(conflict.Day) + "|" + strconv.Itoa(conflict.Period)
		if seenMessages[key] {
			return
		}
		seenMessages[key] = true
		conflicts = append(conflicts, conflict)
	}
	classBusy := map[string]TimetableEntry{}
	teacherBusy := map[string]TimetableEntry{}
	roomBusy := map[string]TimetableEntry{}
	periodCount := map[string]int{}
	for idx, raw := range tt.Entries {
		entry := raw
		if strings.TrimSpace(entry.ID) == "" {
			entry.ID = fmt.Sprintf("entry-%d", idx+1)
		}
		slots := 1
		if entry.DoublePeriod {
			slots = 2
		}
		periodCount[strings.TrimSpace(entry.TeacherID)] += slots
		for offset := 0; offset < slots; offset++ {
			period := entry.Period + offset
			slotKey := fmt.Sprintf("%d|%d", entry.Day, period)
			if unavailable[fmt.Sprintf("%s|%d|%d", strings.TrimSpace(entry.TeacherID), entry.Day, period)] {
				add(Conflict{
					Type: "availability", Day: entry.Day, Period: period, EntryIDs: []string{entry.ID},
					Message: fmt.Sprintf("Teacher %s is unavailable on day %d period %d (%s %s)", entry.TeacherID, entry.Day, period, classDisplay(entry), entry.Subject),
				})
			}
			ck := classKey(entry) + "|" + slotKey
			if other, ok := classBusy[ck]; ok && other.ID != entry.ID {
				add(Conflict{
					Type: "class", Day: entry.Day, Period: period, EntryIDs: []string{other.ID, entry.ID},
					Message: fmt.Sprintf("Class %s is double-booked on day %d period %d (%s and %s)", classDisplay(entry), entry.Day, period, other.Subject, entry.Subject),
				})
			} else {
				classBusy[ck] = entry
			}
			tk := strings.TrimSpace(entry.TeacherID) + "|" + slotKey
			if other, ok := teacherBusy[tk]; ok && other.ID != entry.ID {
				add(Conflict{
					Type: "teacher", Day: entry.Day, Period: period, EntryIDs: []string{other.ID, entry.ID},
					Message: fmt.Sprintf("Teacher %s is double-booked on day %d period %d (%s and %s)", entry.TeacherID, entry.Day, period, classDisplay(other), classDisplay(entry)),
				})
			} else {
				teacherBusy[tk] = entry
			}
			rk := strings.ToLower(strings.TrimSpace(entry.Room)) + "|" + slotKey
			if other, ok := roomBusy[rk]; ok && other.ID != entry.ID {
				add(Conflict{
					Type: "room", Day: entry.Day, Period: period, EntryIDs: []string{other.ID, entry.ID},
					Message: fmt.Sprintf("Room %s is double-booked on day %d period %d (%s and %s)", entry.Room, entry.Day, period, classDisplay(other), classDisplay(entry)),
				})
			} else {
				roomBusy[rk] = entry
			}
		}
	}
	for teacherID, count := range periodCount {
		constraint, ok := constraints[teacherID]
		if ok && constraint.MaxPeriodsPerWeek > 0 && count > constraint.MaxPeriodsPerWeek {
			add(Conflict{
				Type:    "load",
				Message: fmt.Sprintf("Teacher %s has %d periods this week, above the limit of %d", teacherID, count, constraint.MaxPeriodsPerWeek),
			})
		}
	}
	sort.SliceStable(conflicts, func(i, j int) bool {
		if conflicts[i].Day != conflicts[j].Day {
			return conflicts[i].Day < conflicts[j].Day
		}
		if conflicts[i].Period != conflicts[j].Period {
			return conflicts[i].Period < conflicts[j].Period
		}
		if conflicts[i].Type != conflicts[j].Type {
			return conflicts[i].Type < conflicts[j].Type
		}
		return conflicts[i].Message < conflicts[j].Message
	})
	return conflicts
}

// ComputeTimetableLoads returns deterministic weekly and daily teacher loads.
func ComputeTimetableLoads(tt Timetable) []TeacherLoad {
	weekly := map[string]int{}
	byDay := map[string]map[int]int{}
	for _, entry := range tt.Entries {
		teacher := strings.TrimSpace(entry.TeacherID)
		slots := 1
		if entry.DoublePeriod {
			slots = 2
		}
		weekly[teacher] += slots
		if byDay[teacher] == nil {
			byDay[teacher] = map[int]int{}
		}
		byDay[teacher][entry.Day] += slots
	}
	maxes := map[string]int{}
	for _, constraint := range tt.TeacherConstraints {
		maxes[strings.TrimSpace(constraint.TeacherID)] = constraint.MaxPeriodsPerWeek
	}
	ids := make([]string, 0, len(weekly))
	for id := range weekly {
		ids = append(ids, id)
	}
	for id := range maxes {
		if _, ok := weekly[id]; !ok {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	out := make([]TeacherLoad, 0, len(ids))
	for _, id := range ids {
		days := make([]TimetableDayLoad, 0, len(byDay[id]))
		dayKeys := make([]int, 0, len(byDay[id]))
		for day := range byDay[id] {
			dayKeys = append(dayKeys, day)
		}
		sort.Ints(dayKeys)
		for _, day := range dayKeys {
			days = append(days, TimetableDayLoad{Day: day, Periods: byDay[id][day]})
		}
		out = append(out, TeacherLoad{
			TeacherID: id, WeeklyPeriods: weekly[id], MaxPeriodsPerWeek: maxes[id], Days: days,
		})
	}
	return out
}

func normalizePublishInput(in PublishInput) (PublishInput, []int, []Period, map[int]bool, error) {
	in.OperationID = strings.TrimSpace(in.OperationID)
	if in.OperationID == "" || len(in.OperationID) > 200 {
		return PublishInput{}, nil, nil, nil, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	days, err := normalizeDays(in.Days)
	if err != nil {
		return PublishInput{}, nil, nil, nil, err
	}
	periods, err := normalizePeriods(in.Periods)
	if err != nil {
		return PublishInput{}, nil, nil, nil, err
	}
	periodNumbers := map[int]bool{}
	for _, period := range periods {
		periodNumbers[period.Number] = true
	}
	constraints, err := normalizeTeacherConstraints(in.TeacherConstraints, days, periodNumbers)
	if err != nil {
		return PublishInput{}, nil, nil, nil, err
	}
	entries, err := normalizeEntries(in.Entries, days, periodNumbers)
	if err != nil {
		return PublishInput{}, nil, nil, nil, err
	}
	in.Days = days
	in.Periods = periods
	in.TeacherConstraints = constraints
	in.Entries = entries
	return in, days, periods, periodNumbers, nil
}

func publishHash(in PublishInput) string {
	return hashOf(struct {
		Days               []int               `json:"days"`
		Periods            []Period            `json:"periods"`
		Entries            []TimetableEntry    `json:"entries"`
		TeacherConstraints []TeacherConstraint `json:"teacherConstraints"`
	}{in.Days, in.Periods, in.Entries, in.TeacherConstraints})
}

func viewForState(state State) TimetableView {
	tt := state.Timetable
	conflicts := TimetableConflicts(tt)
	return TimetableView{
		Days:               append([]int{}, tt.Days...),
		Periods:            append([]Period{}, tt.Periods...),
		Entries:            append([]TimetableEntry{}, tt.Entries...),
		TeacherConstraints: append([]TeacherConstraint{}, tt.TeacherConstraints...),
		Published:          tt.Published, PublishedVersion: tt.PublishedVersion,
		PublishedAt: tt.PublishedAt, PublishedBy: tt.PublishedBy,
		Conflicts: conflicts, Loads: ComputeTimetableLoads(tt),
	}
}

func normalizeCalendar(in Calendar) (Calendar, error) {
	workingDays, err := normalizeDays(in.WorkingDays)
	if err != nil {
		return Calendar{}, err
	}
	in.WorkingDays = workingDays
	if err := validateTimings(in.Timings); err != nil {
		return Calendar{}, err
	}
	in.Terms = append([]Term{}, in.Terms...)
	in.Events = append([]CalendarEvent{}, in.Events...)
	if len(in.Terms) > 20 {
		return Calendar{}, fmt.Errorf("%w: at most 20 terms are supported", ErrInvalid)
	}
	if len(in.Events) > 500 {
		return Calendar{}, fmt.Errorf("%w: at most 500 calendar events are supported", ErrInvalid)
	}
	if in.Ramadan.StartDate != "" || in.Ramadan.EndDate != "" {
		if !validDate(in.Ramadan.StartDate) || !validDate(in.Ramadan.EndDate) || in.Ramadan.StartDate > in.Ramadan.EndDate {
			return Calendar{}, fmt.Errorf("%w: Ramadan needs valid startDate and endDate with startDate on or before endDate", ErrInvalid)
		}
	}
	for i := range in.Terms {
		term := &in.Terms[i]
		term.ID = strings.TrimSpace(term.ID)
		term.Name = strings.TrimSpace(term.Name)
		term.StartDate = strings.TrimSpace(term.StartDate)
		term.EndDate = strings.TrimSpace(term.EndDate)
		if term.Name == "" || len(term.Name) > 200 {
			return Calendar{}, fmt.Errorf("%w: every term needs a name", ErrInvalid)
		}
		if !validDate(term.StartDate) || !validDate(term.EndDate) || term.StartDate > term.EndDate {
			return Calendar{}, fmt.Errorf("%w: term %q needs valid dates with startDate on or before endDate", ErrInvalid, term.Name)
		}
	}
	for i := range in.Events {
		event := &in.Events[i]
		event.ID = strings.TrimSpace(event.ID)
		event.Title = strings.TrimSpace(event.Title)
		event.Kind = strings.ToLower(strings.TrimSpace(event.Kind))
		event.StartDate = strings.TrimSpace(event.StartDate)
		event.EndDate = strings.TrimSpace(event.EndDate)
		event.StartTime = strings.TrimSpace(event.StartTime)
		event.EndTime = strings.TrimSpace(event.EndTime)
		event.Details = strings.TrimSpace(event.Details)
		if event.Title == "" || len(event.Title) > 200 {
			return Calendar{}, fmt.Errorf("%w: every calendar event needs a title", ErrInvalid)
		}
		if event.Kind != kindHoliday && event.Kind != kindClosure && event.Kind != kindExam && event.Kind != kindEvent {
			return Calendar{}, fmt.Errorf("%w: event kind must be holiday, closure, exam or event", ErrInvalid)
		}
		if event.EndDate == "" {
			event.EndDate = event.StartDate
		}
		if !validDate(event.StartDate) || !validDate(event.EndDate) || event.StartDate > event.EndDate {
			return Calendar{}, fmt.Errorf("%w: event %q needs valid dates with startDate on or before endDate", ErrInvalid, event.Title)
		}
		if (event.StartTime == "") != (event.EndTime == "") {
			return Calendar{}, fmt.Errorf("%w: event %q needs both startTime and endTime", ErrInvalid, event.Title)
		}
		if event.StartTime != "" {
			if event.StartDate != event.EndDate {
				return Calendar{}, fmt.Errorf("%w: timed event %q must start and end on one day", ErrInvalid, event.Title)
			}
			if !validTime(event.StartTime) || !validTime(event.EndTime) || event.StartTime >= event.EndTime {
				return Calendar{}, fmt.Errorf("%w: event %q needs valid times with startTime before endTime", ErrInvalid, event.Title)
			}
		}
		if event.Kind == kindClosure && event.Details == "" {
			return Calendar{}, fmt.Errorf("%w: a closure needs a reason in details", ErrInvalid)
		}
		if len(event.Details) > 1000 {
			return Calendar{}, fmt.Errorf("%w: event details are too long", ErrInvalid)
		}
	}
	return in, nil
}

func validateTimings(t Timings) error {
	windows := []struct {
		name, start, end string
	}{
		{"regular", t.RegularStart, t.RegularEnd},
		{"Friday", t.FridayStart, t.FridayEnd},
		{"Ramadan", t.RamadanStart, t.RamadanEnd},
	}
	for _, window := range windows {
		if !validTime(window.start) || !validTime(window.end) || window.start >= window.end {
			return fmt.Errorf("%w: %s timings need valid start and end times (HH:MM)", ErrInvalid, window.name)
		}
	}
	return nil
}

func dateRangesOverlap(aStart, aEnd, bStart, bEnd string) bool {
	return aStart <= bEnd && bStart <= aEnd
}

func calendarConflicts(cal Calendar) []Conflict {
	conflicts := []Conflict{}
	for i := 0; i < len(cal.Terms); i++ {
		for j := i + 1; j < len(cal.Terms); j++ {
			a, b := cal.Terms[i], cal.Terms[j]
			if dateRangesOverlap(a.StartDate, a.EndDate, b.StartDate, b.EndDate) {
				conflicts = append(conflicts, Conflict{
					Type:    "term_overlap",
					Message: fmt.Sprintf("Terms %q and %q overlap (%s to %s and %s to %s)", a.Name, b.Name, a.StartDate, a.EndDate, b.StartDate, b.EndDate),
				})
			}
		}
	}
	eventLabel := func(e CalendarEvent) string { return e.Kind + " \"" + e.Title + "\"" }
	seen := map[string]bool{}
	for i, event := range cal.Events {
		key := event.Kind + "|" + strings.ToLower(event.Title) + "|" + event.StartDate + "|" + event.EndDate
		if seen[key] {
			conflicts = append(conflicts, Conflict{
				Type: "duplicate_event", Date: event.StartDate,
				Message: fmt.Sprintf("Calendar event %q is duplicated on %s", event.Title, event.StartDate),
			})
		}
		seen[key] = true
		if event.Kind != kindExam {
			continue
		}
		for j, other := range cal.Events {
			if i == j || (other.Kind != kindHoliday && other.Kind != kindClosure) {
				continue
			}
			if dateRangesOverlap(event.StartDate, event.EndDate, other.StartDate, other.EndDate) {
				conflicts = append(conflicts, Conflict{
					Type: "exam_holiday_overlap", Date: event.StartDate,
					Message: fmt.Sprintf("Exam %q overlaps %s (%s to %s)", event.Title, eventLabel(other), other.StartDate, other.EndDate),
				})
			}
		}
	}
	sort.SliceStable(conflicts, func(i, j int) bool {
		if conflicts[i].Date != conflicts[j].Date {
			return conflicts[i].Date < conflicts[j].Date
		}
		if conflicts[i].Type != conflicts[j].Type {
			return conflicts[i].Type < conflicts[j].Type
		}
		return conflicts[i].Message < conflicts[j].Message
	})
	return conflicts
}

func calendarHash(in Calendar) string {
	return hashOf(struct {
		Terms       []Term          `json:"terms"`
		Events      []CalendarEvent `json:"events"`
		Timings     Timings         `json:"timings"`
		Ramadan     RamadanWindow   `json:"ramadan"`
		WorkingDays []int           `json:"workingDays"`
	}{in.Terms, in.Events, in.Timings, in.Ramadan, in.WorkingDays})
}

func calendarTokenFor(tenant, branch string) string {
	return hex.EncodeToString([]byte(tenant)) + "." + hex.EncodeToString([]byte(branch)) + "." + newToken()
}

func parseCalendarToken(token string) (string, string, bool) {
	parts := strings.Split(strings.TrimSpace(token), ".")
	if len(parts) != 3 || len(parts[2]) < 16 {
		return "", "", false
	}
	tenantRaw, errTenant := hex.DecodeString(parts[0])
	branchRaw, errBranch := hex.DecodeString(parts[1])
	if errTenant != nil || errBranch != nil {
		return "", "", false
	}
	tenant, branch := string(tenantRaw), string(branchRaw)
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", false
	}
	return tenant, branch, true
}

func calendarViewForState(state State) CalendarView {
	view := CalendarView{
		Calendar:     state.Calendar,
		Conflicts:    []Conflict{},
		NoticeDrafts: append([]NoticeDraft{}, state.NoticeDrafts...),
	}
	if strings.TrimSpace(state.CalendarToken) != "" {
		view.SubscribeToken = state.CalendarToken
		view.SubscribePath = "/v1/timetable/calendar/ics?token=" + state.CalendarToken
	}
	return view
}

// EffectiveTiming returns the effective hours for one date. Ramadan hours take
// priority, then Friday hours, then regular hours.
func EffectiveTiming(cal Calendar, date string) (TimingWindow, error) {
	date = strings.TrimSpace(date)
	if !validDate(date) {
		return TimingWindow{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	parsed, _ := parseDate(date)
	friday := dayNumber(parsed) == 5
	ramadan := cal.Ramadan.StartDate != "" && date >= cal.Ramadan.StartDate && date <= cal.Ramadan.EndDate
	window := TimingWindow{Date: date, TeachingDay: containsInt(cal.WorkingDays, dayNumber(parsed))}
	for _, event := range cal.Events {
		if (event.Kind == kindHoliday || event.Kind == kindClosure) &&
			date >= event.StartDate && date <= event.EndDate {
			window.TeachingDay = false
			break
		}
	}
	switch {
	case ramadan && friday:
		window.Kind, window.Start, window.End = "ramadan_friday", cal.Timings.RamadanStart, cal.Timings.RamadanEnd
	case ramadan:
		window.Kind, window.Start, window.End = "ramadan", cal.Timings.RamadanStart, cal.Timings.RamadanEnd
	case friday:
		window.Kind, window.Start, window.End = "friday", cal.Timings.FridayStart, cal.Timings.FridayEnd
	default:
		window.Kind, window.Start, window.End = "regular", cal.Timings.RegularStart, cal.Timings.RegularEnd
	}
	return window, nil
}

// TeachingDayCount counts working days in [from, to] that are not holidays or closures.
func TeachingDayCount(cal Calendar, from, to string) (TeachingDays, error) {
	from, to = strings.TrimSpace(from), strings.TrimSpace(to)
	if !validDate(from) || !validDate(to) || from > to {
		return TeachingDays{}, fmt.Errorf("%w: from and to must be valid dates with from on or before to", ErrInvalid)
	}
	start, _ := parseDate(from)
	end, _ := parseDate(to)
	blocked := map[string]bool{}
	for _, event := range cal.Events {
		if event.Kind != kindHoliday && event.Kind != kindClosure {
			continue
		}
		day, _ := parseDate(event.StartDate)
		last, _ := parseDate(event.EndDate)
		for !day.After(last) {
			if day.Format(dateLayout) >= from && day.Format(dateLayout) <= to {
				blocked[day.Format(dateLayout)] = true
			}
			day = day.AddDate(0, 0, 1)
		}
	}
	result := TeachingDays{From: from, To: to, WorkingDays: append([]int(nil), cal.WorkingDays...)}
	for day := start; !day.After(end); day = day.AddDate(0, 0, 1) {
		result.TotalDays++
		if !containsInt(cal.WorkingDays, dayNumber(day)) {
			continue
		}
		if blocked[day.Format(dateLayout)] {
			continue
		}
		result.TeachingDays++
	}
	result.Holidays = len(blocked)
	return result, nil
}

func normalizeAssessments(in []AssessmentCycle) ([]AssessmentCycle, error) {
	if len(in) > 100 {
		return nil, fmt.Errorf("%w: at most 100 assessment cycles are supported", ErrInvalid)
	}
	out := make([]AssessmentCycle, 0, len(in))
	termWeights := map[string]int{}
	for _, cycle := range in {
		cycle.ID = strings.TrimSpace(cycle.ID)
		cycle.Title = strings.TrimSpace(cycle.Title)
		cycle.Kind = strings.ToLower(strings.TrimSpace(cycle.Kind))
		cycle.Term = strings.TrimSpace(cycle.Term)
		cycle.StartDate = strings.TrimSpace(cycle.StartDate)
		cycle.EndDate = strings.TrimSpace(cycle.EndDate)
		if cycle.Title == "" || len(cycle.Title) > 200 {
			return nil, fmt.Errorf("%w: every assessment cycle needs a title", ErrInvalid)
		}
		if cycle.Kind != kindWeekly && cycle.Kind != kindMonthly && cycle.Kind != kindMidTerm && cycle.Kind != kindAnnual {
			return nil, fmt.Errorf("%w: assessment kind must be weekly, monthly, mid_term or annual", ErrInvalid)
		}
		if cycle.Term == "" || len(cycle.Term) > 100 {
			return nil, fmt.Errorf("%w: every assessment cycle needs a term", ErrInvalid)
		}
		if !validDate(cycle.StartDate) || !validDate(cycle.EndDate) || cycle.StartDate > cycle.EndDate {
			return nil, fmt.Errorf("%w: assessment %q needs valid dates with startDate on or before endDate", ErrInvalid, cycle.Title)
		}
		if cycle.WeightPercent < 1 || cycle.WeightPercent > 100 {
			return nil, fmt.Errorf("%w: weightPercent must be between 1 and 100", ErrInvalid)
		}
		if len(cycle.Syllabus) == 0 {
			return nil, fmt.Errorf("%w: assessment %q needs at least one syllabus range", ErrInvalid, cycle.Title)
		}
		if len(cycle.Papers) == 0 {
			return nil, fmt.Errorf("%w: assessment %q needs at least one datesheet paper", ErrInvalid, cycle.Title)
		}
		for i := range cycle.Syllabus {
			item := &cycle.Syllabus[i]
			item.ClassLabel = strings.TrimSpace(item.ClassLabel)
			item.Subject = strings.TrimSpace(item.Subject)
			item.Range = strings.TrimSpace(item.Range)
			if item.ClassLabel == "" || item.Subject == "" || item.Range == "" {
				return nil, fmt.Errorf("%w: every syllabus range needs classLabel, subject and range", ErrInvalid)
			}
			if len(item.Range) > 500 {
				return nil, fmt.Errorf("%w: syllabus range is too long", ErrInvalid)
			}
		}
		for i := range cycle.Papers {
			paper := &cycle.Papers[i]
			paper.Date = strings.TrimSpace(paper.Date)
			paper.StartTime = strings.TrimSpace(paper.StartTime)
			paper.EndTime = strings.TrimSpace(paper.EndTime)
			paper.ClassLabel = strings.TrimSpace(paper.ClassLabel)
			paper.Subject = strings.TrimSpace(paper.Subject)
			paper.TeacherID = strings.TrimSpace(paper.TeacherID)
			paper.Room = strings.TrimSpace(paper.Room)
			if !validDate(paper.Date) || paper.Date < cycle.StartDate || paper.Date > cycle.EndDate {
				return nil, fmt.Errorf("%w: paper for %q must be dated inside the assessment window", ErrInvalid, cycle.Title)
			}
			if !validTime(paper.StartTime) || !validTime(paper.EndTime) || paper.StartTime >= paper.EndTime {
				return nil, fmt.Errorf("%w: paper for %q needs valid startTime and endTime", ErrInvalid, cycle.Title)
			}
			if paper.ClassLabel == "" || paper.Subject == "" || paper.TeacherID == "" || paper.Room == "" {
				return nil, fmt.Errorf("%w: every paper needs classLabel, subject, teacherId and room", ErrInvalid)
			}
		}
		termWeights[cycle.Term] += cycle.WeightPercent
		if termWeights[cycle.Term] > 100 {
			return nil, fmt.Errorf("%w: assessment weights in term %q exceed 100", ErrInvalid, cycle.Term)
		}
		out = append(out, cycle)
	}
	return out, nil
}

func assessmentConflicts(cycles []AssessmentCycle) []Conflict {
	conflicts := []Conflict{}
	add := func(conflict Conflict) {
		conflicts = append(conflicts, conflict)
	}
	for i, a := range cycles {
		for j := i + 1; j < len(cycles); j++ {
			b := cycles[j]
			for _, pa := range a.Papers {
				for _, pb := range b.Papers {
					if pa.Date != pb.Date || !(pa.StartTime < pb.EndTime && pb.StartTime < pa.EndTime) {
						continue
					}
					if pa.TeacherID == pb.TeacherID {
						add(Conflict{Type: "teacher", Date: pa.Date,
							Message: fmt.Sprintf("Teacher %s is double-booked on %s %s-%s (%s %s vs %s %s)", pa.TeacherID, pa.Date, pa.StartTime, pa.EndTime, pa.ClassLabel, pa.Subject, pb.ClassLabel, pb.Subject)})
					}
					if strings.EqualFold(pa.Room, pb.Room) {
						add(Conflict{Type: "room", Date: pa.Date,
							Message: fmt.Sprintf("Room %s is double-booked on %s %s-%s (%s %s vs %s %s)", pa.Room, pa.Date, pa.StartTime, pa.EndTime, pa.ClassLabel, pa.Subject, pb.ClassLabel, pb.Subject)})
					}
					if strings.EqualFold(pa.ClassLabel, pb.ClassLabel) {
						add(Conflict{Type: "class", Date: pa.Date,
							Message: fmt.Sprintf("Class %s is double-booked on %s %s-%s (%s vs %s)", pa.ClassLabel, pa.Date, pa.StartTime, pa.EndTime, pa.Subject, pb.Subject)})
					}
				}
			}
		}
	}
	sort.SliceStable(conflicts, func(i, j int) bool {
		if conflicts[i].Date != conflicts[j].Date {
			return conflicts[i].Date < conflicts[j].Date
		}
		if conflicts[i].Type != conflicts[j].Type {
			return conflicts[i].Type < conflicts[j].Type
		}
		return conflicts[i].Message < conflicts[j].Message
	})
	return conflicts
}

func assessmentHash(cycles []AssessmentCycle) string {
	return hashOf(struct {
		Cycles []AssessmentCycle `json:"cycles"`
	}{cycles})
}

func assessmentViewForState(state State) AssessmentView {
	termTotals := map[string]int{}
	loads := map[string]*AssessmentTeacherLoad{}
	for _, cycle := range state.Assessments {
		termTotals[cycle.Term] += cycle.WeightPercent
		for _, paper := range cycle.Papers {
			load := loads[paper.TeacherID]
			if load == nil {
				load = &AssessmentTeacherLoad{TeacherID: paper.TeacherID}
				loads[paper.TeacherID] = load
			}
			load.Papers++
			start, _ := time.Parse(timeLayout, paper.StartTime)
			end, _ := time.Parse(timeLayout, paper.EndTime)
			load.TotalMinutes += int(end.Sub(start).Minutes())
			if !containsString(load.Dates, paper.Date) {
				load.Dates = append(load.Dates, paper.Date)
			}
		}
	}
	terms := make([]string, 0, len(termTotals))
	for term := range termTotals {
		terms = append(terms, term)
	}
	sort.Strings(terms)
	weights := make([]TermWeight, 0, len(terms))
	for _, term := range terms {
		weights = append(weights, TermWeight{Term: term, WeightPercent: termTotals[term]})
	}
	teacherIDs := make([]string, 0, len(loads))
	for id := range loads {
		teacherIDs = append(teacherIDs, id)
	}
	sort.Strings(teacherIDs)
	teacherLoads := make([]AssessmentTeacherLoad, 0, len(teacherIDs))
	for _, id := range teacherIDs {
		load := loads[id]
		sort.Strings(load.Dates)
		teacherLoads = append(teacherLoads, *load)
	}
	notices := []NoticeDraft{}
	for _, draft := range state.NoticeDrafts {
		if draft.Kind == noticeAssess {
			notices = append(notices, draft)
		}
	}
	return AssessmentView{
		Items:       append([]AssessmentCycle{}, state.Assessments...),
		TermWeights: weights, TeacherLoads: teacherLoads, NoticeDrafts: notices,
	}
}

func containsString(items []string, want string) bool {
	for _, item := range items {
		if item == want {
			return true
		}
	}
	return false
}

func assessmentNotices(cycles []AssessmentCycle, now time.Time) []NoticeDraft {
	kindLabel := map[string]string{"weekly": "weekly", "monthly": "monthly", "mid_term": "mid-term", "annual": "annual"}
	out := []NoticeDraft{}
	for _, cycle := range cycles {
		byClass := map[string][]ExamPaper{}
		classes := []string{}
		for _, paper := range cycle.Papers {
			if _, ok := byClass[paper.ClassLabel]; !ok {
				classes = append(classes, paper.ClassLabel)
			}
			byClass[paper.ClassLabel] = append(byClass[paper.ClassLabel], paper)
		}
		sort.Strings(classes)
		for _, classLabel := range classes {
			papers := byClass[classLabel]
			sort.SliceStable(papers, func(i, j int) bool {
				if papers[i].Date != papers[j].Date {
					return papers[i].Date < papers[j].Date
				}
				return papers[i].StartTime < papers[j].StartTime
			})
			paperEn := make([]string, 0, len(papers))
			paperUr := make([]string, 0, len(papers))
			for _, paper := range papers {
				paperEn = append(paperEn, fmt.Sprintf("%s %s (%s-%s)", paper.Date, paper.Subject, paper.StartTime, paper.EndTime))
				paperUr = append(paperUr, fmt.Sprintf("%s %s (%s-%s)", paper.Date, paper.Subject, paper.StartTime, paper.EndTime))
			}
			syllabusEn := []string{}
			syllabusUr := []string{}
			for _, item := range cycle.Syllabus {
				if item.ClassLabel == classLabel {
					syllabusEn = append(syllabusEn, item.Subject+": "+item.Range)
					syllabusUr = append(syllabusUr, item.Subject+": "+item.Range)
				}
			}
			out = append(out, NoticeDraft{
				ID: newID(), Kind: noticeAssess, CycleID: cycle.ID, ClassLabel: classLabel, CreatedAt: now,
				Title: fmt.Sprintf("%s - %s", cycle.Title, classLabel),
				BodyEn: fmt.Sprintf("Dear Parents, the %s assessment %q for %s is scheduled from %s to %s. Weight: %d%%. Papers: %s. Syllabus: %s.",
					kindLabel[cycle.Kind], cycle.Title, classLabel, cycle.StartDate, cycle.EndDate, cycle.WeightPercent,
					strings.Join(paperEn, "; "), strings.Join(syllabusEn, "; ")),
				BodyUr: fmt.Sprintf("محترم والدین، %s کے لیے %s (%s) کی تاریخ %s سے %s تک مقرر ہے۔ وزن: %d٪۔ پرچے: %s۔ نصاب: %s۔",
					classLabel, cycle.Title, kindLabel[cycle.Kind], cycle.StartDate, cycle.EndDate, cycle.WeightPercent,
					strings.Join(paperUr, "; "), strings.Join(syllabusUr, "; ")),
			})
		}
	}
	return out
}

func normalizeClosure(in ClosureInput) (ClosureInput, error) {
	in.OperationID = strings.TrimSpace(in.OperationID)
	in.Date = strings.TrimSpace(in.Date)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.OperationID == "" || len(in.OperationID) > 200 {
		return ClosureInput{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	if !validDate(in.Date) {
		return ClosureInput{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	if in.Reason == "" || len(in.Reason) > 500 {
		return ClosureInput{}, fmt.Errorf("%w: a closure reason is required", ErrInvalid)
	}
	return in, nil
}

func closureHash(in ClosureInput) string {
	return hashOf(struct {
		Date   string `json:"date"`
		Reason string `json:"reason"`
	}{in.Date, in.Reason})
}

func calendarClosureConflict(cal Calendar, date string) []Conflict {
	conflicts := []Conflict{}
	for _, event := range cal.Events {
		if (event.Kind == kindHoliday || event.Kind == kindClosure) && dateRangesOverlap(date, date, event.StartDate, event.EndDate) {
			conflicts = append(conflicts, Conflict{
				Type: "closure_overlap", Date: date,
				Message: fmt.Sprintf("A %s already covers %s (%s)", event.Kind, date, event.Title),
			})
		}
	}
	return conflicts
}

// BuildICS renders the calendar as an RFC 5545 payload for phone subscription.
// It contains no student or staff personal data. Property names are written
// verbatim; only text values are escaped. Lines fold at 75 octets without
// splitting a UTF-8 rune.
func BuildICS(cal Calendar) string {
	var b strings.Builder
	writeLine := func(line string) {
		limit := 75
		for len(line) > limit {
			cut := limit
			for cut > 0 && !utf8.RuneStart(line[cut]) {
				cut--
			}
			if cut == 0 {
				cut = limit
			}
			b.WriteString(line[:cut])
			b.WriteString("\r\n ")
			line = line[cut:]
			limit = 74
		}
		b.WriteString(line)
		b.WriteString("\r\n")
	}
	stamp := cal.UpdatedAt.UTC()
	if cal.UpdatedAt.IsZero() {
		stamp = time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	}
	dtstamp := stamp.Format("20060102T150405Z")
	writeLine("BEGIN:VCALENDAR")
	writeLine("VERSION:2.0")
	writeLine("PRODID:-//CampusCore//Academic Calendar//EN")
	writeLine("CALSCALE:GREGORIAN")
	writeLine("METHOD:PUBLISH")
	writeLine("X-WR-CALNAME:" + escapeICSText("Academic Calendar"))
	formatStamp := func(date string) string { return strings.ReplaceAll(date, "-", "") }
	nextDate := func(date string) string {
		parsed, err := parseDate(date)
		if err != nil {
			return formatStamp(date)
		}
		return parsed.AddDate(0, 0, 1).Format("20060102")
	}
	for i, term := range cal.Terms {
		uid := term.ID
		if uid == "" {
			uid = fmt.Sprintf("term-%d", i+1)
		}
		writeLine("BEGIN:VEVENT")
		writeLine("UID:" + escapeICSText(uid+"@campuscore"))
		writeLine("DTSTAMP:" + dtstamp)
		writeLine("DTSTART;VALUE=DATE:" + formatStamp(term.StartDate))
		writeLine("DTEND;VALUE=DATE:" + nextDate(term.EndDate))
		writeLine("SUMMARY:" + escapeICSText("Term: "+term.Name))
		writeLine("END:VEVENT")
	}
	for i, event := range cal.Events {
		uid := event.ID
		if uid == "" {
			uid = fmt.Sprintf("event-%d", i+1)
		}
		writeLine("BEGIN:VEVENT")
		writeLine("UID:" + escapeICSText(uid+"@campuscore"))
		writeLine("DTSTAMP:" + dtstamp)
		startDate := event.StartDate
		endDate := event.EndDate
		if endDate == "" {
			endDate = startDate
		}
		if event.StartTime != "" && event.EndTime != "" {
			writeLine("DTSTART:" + formatStamp(startDate) + "T" + strings.ReplaceAll(event.StartTime, ":", "") + "00")
			writeLine("DTEND:" + formatStamp(startDate) + "T" + strings.ReplaceAll(event.EndTime, ":", "") + "00")
		} else {
			writeLine("DTSTART;VALUE=DATE:" + formatStamp(startDate))
			writeLine("DTEND;VALUE=DATE:" + nextDate(endDate))
		}
		writeLine("SUMMARY:" + escapeICSText(event.Title))
		desc := event.Kind
		if event.Details != "" {
			desc += ": " + event.Details
		}
		writeLine("DESCRIPTION:" + escapeICSText(desc))
		writeLine("END:VEVENT")
	}
	writeLine("END:VCALENDAR")
	return b.String()
}

func escapeICSText(value string) string {
	value = strings.ReplaceAll(value, "\r", "")
	replacer := strings.NewReplacer("\\", "\\\\", ",", "\\,", ";", "\\;", "\n", "\\n")
	return replacer.Replace(value)
}
