// Package fees_accounts_and_cash implements C-09 defaulter management: ageing,
// a kind-tone reminder ladder (reminder, call, meeting), promise-to-pay
// tracking and a family-level view. It never edits fee ledger entries; each
// stage and promise decision is appended as its own record.
package fees_accounts_and_cash

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode"
)

const (
	// ActionRead reads the defaulter and family ageing view.
	ActionRead = "fees.defaulter.read"
	// ActionManage records ladder stages and promise-to-pay decisions.
	ActionManage = "fees.defaulter.manage"

	StageReminder = "reminder"
	StageCall     = "call"
	StageMeeting  = "meeting"

	PromiseOpen      = "open"
	PromiseKept      = "kept"
	PromiseBroken    = "broken"
	PromiseCancelled = "cancelled"

	PromiseKindCreated = "created"

	BucketCurrent = "current"
	Bucket1to7    = "1_7"
	Bucket8to30   = "8_30"
	Bucket31to60  = "31_60"
	Bucket61plus  = "61_plus"
)

var (
	ErrScope             = errors.New("fees_accounts_and_cash: tenant and branch are required")
	ErrInvalid           = errors.New("fees_accounts_and_cash: invalid request")
	ErrUnsafeTone        = errors.New("fees_accounts_and_cash: the message uses shaming or threatening words")
	ErrNoDues            = errors.New("fees_accounts_and_cash: the student has no overdue balance")
	ErrStageSkipped      = errors.New("fees_accounts_and_cash: the ladder stage must follow the earlier stage and wait for its ageing threshold")
	ErrStageAlready      = errors.New("fees_accounts_and_cash: this ladder stage is already recorded for the student")
	ErrPromiseNotFound   = errors.New("fees_accounts_and_cash: the promise-to-pay was not found")
	ErrPromiseDecided    = errors.New("fees_accounts_and_cash: the promise-to-pay is already decided")
	ErrPromiseOpen       = errors.New("fees_accounts_and_cash: the student already has an open promise-to-pay")
	ErrPromiseAmount     = errors.New("fees_accounts_and_cash: the promise amount must be positive and not above the overdue balance")
	ErrOperationConflict = errors.New("fees_accounts_and_cash: the operation id was already used with different data")
	ErrStoreClosed       = errors.New("fees_accounts_and_cash: the store is not configured")
)

// StudentDue is one student's outstanding balance in one currency for a branch.
type StudentDue struct {
	StudentID    string
	StudentName  string
	ClassLabel   string
	FamilyID     string
	GuardianName string
	AmountMinor  int64
	Currency     string
	OldestDueOn  time.Time
}

// StageEvent is one appended ladder step for a student.
type StageEvent struct {
	ID          string
	StudentID   string
	FamilyID    string
	Stage       string
	Message     string
	OperationID string
	ActorID     string
	CreatedAt   time.Time
}

// PromiseEvent is one appended promise-to-pay event: created, kept, broken or
// cancelled. The current state is derived from the event order; earlier events
// never change.
type PromiseEvent struct {
	ID          string
	PromiseID   string
	StudentID   string
	FamilyID    string
	Kind        string
	AmountMinor int64
	Currency    string
	PromisedOn  time.Time
	Note        string
	OperationID string
	ActorID     string
	CreatedAt   time.Time
}

// Store is the persistence boundary for the defaulter view and its append-only
// events.
type Store interface {
	LoadDues(ctx context.Context, tenantID, branchID string) ([]StudentDue, error)
	AppendStageEvent(ctx context.Context, tenantID, branchID string, ev StageEvent) (StageEvent, bool, error)
	ListStageEvents(ctx context.Context, tenantID, branchID string) ([]StageEvent, error)
	AppendPromiseEvent(ctx context.Context, tenantID, branchID string, ev PromiseEvent) (PromiseEvent, bool, error)
	ListPromiseEvents(ctx context.Context, tenantID, branchID string) ([]PromiseEvent, error)
}

// StageInput records one ladder step for a student.
type StageInput struct {
	OperationID string
	StudentID   string
	Stage       string
	Message     string
}

// PromiseInput creates a promise-to-pay. Amount is integer minor units.
type PromiseInput struct {
	OperationID string
	StudentID   string
	AmountMinor int64
	Currency    string
	PromisedOn  string
	Note        string
}

// PromiseDecision closes an open promise-to-pay.
type PromiseDecision struct {
	OperationID string
	Decision    string
	Note        string
}

// Service applies the defaulter rules over a Store. Now is injectable for
// deterministic ageing and tests.
type Service struct {
	Store Store
	Now   func() time.Time
}

// NowTime returns the service clock in UTC.
func (s *Service) NowTime() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

// OverviewView is the family-level ageing view returned to the client.
type OverviewView struct {
	AsOf        string       `json:"asOf"`
	GeneratedAt string       `json:"generatedAt"`
	Families    []FamilyView `json:"families"`
}

type FamilyView struct {
	FamilyID              string        `json:"familyId"`
	GuardianName          string        `json:"guardianName,omitempty"`
	Currency              string        `json:"currency"`
	TotalOutstandingMinor int64         `json:"totalOutstandingMinor"`
	OldestDueOn           string        `json:"oldestDueOn,omitempty"`
	MaxDaysOverdue        int           `json:"maxDaysOverdue"`
	AgeingBucket          string        `json:"ageingBucket"`
	Students              []StudentView `json:"students"`
	CallTasks             []TaskView    `json:"callTasks"`
}

type StudentView struct {
	StudentID    string       `json:"studentId"`
	StudentName  string       `json:"studentName"`
	ClassLabel   string       `json:"classLabel,omitempty"`
	AmountMinor  int64        `json:"amountMinor"`
	DaysOverdue  int          `json:"daysOverdue"`
	AgeingBucket string       `json:"ageingBucket"`
	CurrentStage string       `json:"currentStage,omitempty"`
	NextStage    string       `json:"nextStage,omitempty"`
	OpenPromise  *PromiseView `json:"openPromise,omitempty"`
}

type PromiseView struct {
	PromiseID   string `json:"promiseId"`
	StudentID   string `json:"studentId"`
	FamilyID    string `json:"familyId,omitempty"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	PromisedOn  string `json:"promisedOn"`
	State       string `json:"state"`
	Note        string `json:"note,omitempty"`
	CreatedAt   string `json:"createdAt,omitempty"`
	DecidedAt   string `json:"decidedAt,omitempty"`
}

type TaskView struct {
	TaskID      string `json:"taskId"`
	StudentID   string `json:"studentId"`
	StudentName string `json:"studentName,omitempty"`
	Stage       string `json:"stage"`
	Status      string `json:"status"`
	CreatedAt   string `json:"createdAt"`
}

type StageEventView struct {
	ID          string `json:"id"`
	StudentID   string `json:"studentId"`
	FamilyID    string `json:"familyId,omitempty"`
	Stage       string `json:"stage"`
	Message     string `json:"message"`
	OperationID string `json:"operationId"`
	CreatedAt   string `json:"createdAt"`
}

type StageCommandResult struct {
	Event    StageEventView `json:"event"`
	Replayed bool           `json:"replayed"`
}

type PromiseCommandResult struct {
	Promise  PromiseView `json:"promise"`
	Replayed bool        `json:"replayed"`
}

// AgeingBucket classifies days overdue into the ageing bands.
func AgeingBucket(days int) string {
	switch {
	case days <= 0:
		return BucketCurrent
	case days <= 7:
		return Bucket1to7
	case days <= 30:
		return Bucket8to30
	case days <= 60:
		return Bucket31to60
	default:
		return Bucket61plus
	}
}

// DaysOverdue counts whole UTC days since the oldest open charge date.
func DaysOverdue(asOf, oldest time.Time) int {
	if oldest.IsZero() {
		return 0
	}
	asDate := time.Date(asOf.UTC().Year(), asOf.UTC().Month(), asOf.UTC().Day(), 0, 0, 0, 0, time.UTC)
	dueDate := time.Date(oldest.UTC().Year(), oldest.UTC().Month(), oldest.UTC().Day(), 0, 0, 0, 0, time.UTC)
	days := int(asDate.Sub(dueDate).Hours() / 24)
	if days < 0 {
		return 0
	}
	return days
}

func stageRank(stage string) int {
	switch stage {
	case StageReminder:
		return 1
	case StageCall:
		return 2
	case StageMeeting:
		return 3
	default:
		return 0
	}
}

func validStage(stage string) bool { return stageRank(stage) > 0 }

// NextStage returns the only stage the student may receive next. The ladder is
// sequential: reminder at day 1, call at day 8, meeting at day 31. An older
// balance does not skip a stage and does not shame.
func NextStage(current string, daysOverdue int) string {
	switch current {
	case "":
		if daysOverdue >= 1 {
			return StageReminder
		}
	case StageReminder:
		if daysOverdue >= 8 {
			return StageCall
		}
	case StageCall:
		if daysOverdue >= 31 {
			return StageMeeting
		}
	}
	return ""
}

// DefaultMessage returns a polite template for the stage, in plain English.
func DefaultMessage(stage string) (string, error) {
	switch stage {
	case StageReminder:
		return "Assalam-o-Alaikum. This is a polite reminder that a school fee balance is outstanding. If it is already paid, please ignore this message. Thank you.", nil
	case StageCall:
		return "Assalam-o-Alaikum. We would like a short phone call to agree on a comfortable payment plan for the school fee balance. Please tell us a suitable time. Thank you.", nil
	case StageMeeting:
		return "Assalam-o-Alaikum. We would appreciate a brief meeting at your convenience to review the school fee balance and agree on a payment plan for your family. Thank you.", nil
	default:
		return "", fmt.Errorf("%w: unknown stage", ErrInvalid)
	}
}

var blockedToneWords = map[string]struct{}{
	"shame": {}, "shamed": {}, "shameful": {}, "shaming": {}, "ashamed": {},
	"humiliate": {}, "humiliated": {}, "humiliating": {}, "embarrass": {},
	"embarrassed": {}, "thief": {}, "thieves": {}, "steal": {}, "stolen": {},
	"fraud": {}, "cheat": {}, "cheated": {}, "liar": {}, "criminal": {},
	"police": {}, "court": {}, "jail": {}, "prison": {}, "blacklist": {},
	"blacklisted": {}, "defame": {}, "insult": {}, "publicly": {}, "beware": {},
	"defaulter": {}, "defaulters": {},
	"sharm": {}, "sharminda": {}, "sharmindagi": {}, "chor": {}, "badnam": {},
	"zillat": {}, "jhoota": {}, "jhoot": {},
	"شرم": {}, "شرمندہ": {}, "چور": {}, "بدنام": {}, "ذلت": {}, "جھوٹ": {},
}

var blockedTonePhrases = []string{
	"name and shame", "legal action", "send police", "qarz chor",
}

// ValidateTone refuses empty or shaming/threatening wording. The check is a
// word list plus a few phrases, so a polite reminder with ordinary fee words
// still passes.
func ValidateTone(text string) error {
	trimmed := strings.TrimSpace(text)
	if trimmed == "" {
		return fmt.Errorf("%w: the message is required", ErrInvalid)
	}
	if len([]rune(trimmed)) > 500 {
		return fmt.Errorf("%w: the message must be at most 500 characters", ErrInvalid)
	}
	lower := strings.ToLower(trimmed)
	words := strings.FieldsFunc(lower, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	for _, word := range words {
		if _, bad := blockedToneWords[word]; bad {
			return fmt.Errorf("%w: %q", ErrUnsafeTone, word)
		}
	}
	for _, phrase := range blockedTonePhrases {
		if strings.Contains(lower, phrase) {
			return fmt.Errorf("%w: %q", ErrUnsafeTone, phrase)
		}
	}
	return nil
}

func normalizeCurrency(value string) string {
	return strings.ToUpper(strings.TrimSpace(value))
}

func validCurrency(value string) bool {
	if len(value) != 3 {
		return false
	}
	for _, r := range value {
		if r < 'A' || r > 'Z' {
			return false
		}
	}
	return true
}

func newUUID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

func cleanScope(tenantID, branchID, actorID string) (string, string, string, error) {
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return "", "", "", ErrScope
	}
	return tenant, branch, actor, nil
}

// Overview builds the family-level ageing view for a branch.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string, asOf time.Time) (OverviewView, error) {
	if s == nil || s.Store == nil {
		return OverviewView{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return OverviewView{}, ErrScope
	}
	dues, err := s.Store.LoadDues(ctx, tenant, branch)
	if err != nil {
		return OverviewView{}, err
	}
	stages, err := s.Store.ListStageEvents(ctx, tenant, branch)
	if err != nil {
		return OverviewView{}, err
	}
	promises, err := s.Store.ListPromiseEvents(ctx, tenant, branch)
	if err != nil {
		return OverviewView{}, err
	}
	if asOf.IsZero() {
		asOf = s.NowTime()
	}
	return BuildOverview(dues, stages, promises, asOf), nil
}

// BuildOverview is the pure ageing and family grouping step.
func BuildOverview(dues []StudentDue, stages []StageEvent, promises []PromiseEvent, asOf time.Time) OverviewView {
	asOf = asOf.UTC()
	view := OverviewView{
		AsOf:        asOf.Format("2006-01-02"),
		GeneratedAt: asOf.Format(time.RFC3339),
		Families:    []FamilyView{},
	}

	stageByStudent := map[string][]StageEvent{}
	for _, ev := range stages {
		stageByStudent[ev.StudentID] = append(stageByStudent[ev.StudentID], ev)
	}
	promiseByStudent := promiseStateByStudent(promises)

	type familyBuilder struct {
		key      string
		family   string
		guardian string
		currency string
		total    int64
		oldest   time.Time
		maxDays  int
		students []StudentView
		tasks    []TaskView
	}
	families := map[string]*familyBuilder{}
	order := make([]string, 0)

	for _, due := range dues {
		studentID := strings.TrimSpace(due.StudentID)
		if studentID == "" || due.AmountMinor <= 0 {
			continue
		}
		currency := normalizeCurrency(due.Currency)
		familyID := strings.TrimSpace(due.FamilyID)
		if familyID == "" {
			familyID = "student:" + studentID
		}
		key := familyID + "|" + currency
		builder, ok := families[key]
		if !ok {
			builder = &familyBuilder{key: key, family: familyID, guardian: strings.TrimSpace(due.GuardianName), currency: currency}
			families[key] = builder
			order = append(order, key)
		}
		if builder.guardian == "" {
			builder.guardian = strings.TrimSpace(due.GuardianName)
		}

		days := DaysOverdue(asOf, due.OldestDueOn)
		studentStages := stageByStudent[studentID]
		current := ""
		tasks := []TaskView{}
		for _, ev := range studentStages {
			if stageRank(ev.Stage) > stageRank(current) {
				current = ev.Stage
			}
			if ev.Stage == StageCall || ev.Stage == StageMeeting {
				tasks = append(tasks, TaskView{
					TaskID:      ev.ID,
					StudentID:   studentID,
					StudentName: due.StudentName,
					Stage:       ev.Stage,
					Status:      "open",
					CreatedAt:   ev.CreatedAt.UTC().Format(time.RFC3339),
				})
			}
		}
		studentView := StudentView{
			StudentID:    studentID,
			StudentName:  due.StudentName,
			ClassLabel:   strings.TrimSpace(due.ClassLabel),
			AmountMinor:  due.AmountMinor,
			DaysOverdue:  days,
			AgeingBucket: AgeingBucket(days),
			CurrentStage: current,
			NextStage:    NextStage(current, days),
			OpenPromise:  promiseByStudent[studentID],
		}
		builder.total += due.AmountMinor
		builder.students = append(builder.students, studentView)
		builder.tasks = append(builder.tasks, tasks...)
		if builder.oldest.IsZero() || (!due.OldestDueOn.IsZero() && due.OldestDueOn.Before(builder.oldest)) {
			if !due.OldestDueOn.IsZero() {
				builder.oldest = due.OldestDueOn
			}
		}
		if days > builder.maxDays {
			builder.maxDays = days
		}
	}

	for _, key := range order {
		builder := families[key]
		sort.SliceStable(builder.students, func(i, j int) bool {
			if builder.students[i].StudentName != builder.students[j].StudentName {
				return builder.students[i].StudentName < builder.students[j].StudentName
			}
			return builder.students[i].StudentID < builder.students[j].StudentID
		})
		familyView := FamilyView{
			FamilyID:              builder.family,
			GuardianName:          builder.guardian,
			Currency:              builder.currency,
			TotalOutstandingMinor: builder.total,
			MaxDaysOverdue:        builder.maxDays,
			AgeingBucket:          AgeingBucket(builder.maxDays),
			Students:              builder.students,
			CallTasks:             builder.tasks,
		}
		if !builder.oldest.IsZero() {
			familyView.OldestDueOn = builder.oldest.UTC().Format("2006-01-02")
		}
		view.Families = append(view.Families, familyView)
	}
	sort.SliceStable(view.Families, func(i, j int) bool {
		a, b := view.Families[i], view.Families[j]
		if a.GuardianName != b.GuardianName {
			return a.GuardianName < b.GuardianName
		}
		if a.FamilyID != b.FamilyID {
			return a.FamilyID < b.FamilyID
		}
		return a.Currency < b.Currency
	})
	return view
}

// promiseStateByStudent returns the newest open promise per student.
func promiseStateByStudent(events []PromiseEvent) map[string]*PromiseView {
	ordered := append([]PromiseEvent(nil), events...)
	sort.SliceStable(ordered, func(i, j int) bool {
		if !ordered[i].CreatedAt.Equal(ordered[j].CreatedAt) {
			return ordered[i].CreatedAt.Before(ordered[j].CreatedAt)
		}
		return ordered[i].ID < ordered[j].ID
	})
	states := map[string]*PromiseView{}
	createdAt := map[string]string{}
	for _, ev := range ordered {
		view, ok := states[ev.PromiseID]
		if !ok {
			view = &PromiseView{
				PromiseID:   ev.PromiseID,
				StudentID:   ev.StudentID,
				FamilyID:    ev.FamilyID,
				AmountMinor: ev.AmountMinor,
				Currency:    ev.Currency,
				PromisedOn:  ev.PromisedOn.UTC().Format("2006-01-02"),
				State:       PromiseOpen,
			}
			if !ev.CreatedAt.IsZero() {
				createdAt[ev.PromiseID] = ev.CreatedAt.UTC().Format(time.RFC3339)
				view.CreatedAt = createdAt[ev.PromiseID]
			}
			states[ev.PromiseID] = view
		}
		if ev.Kind != PromiseKindCreated {
			view.State = ev.Kind
			view.Note = ev.Note
			if !ev.CreatedAt.IsZero() {
				view.DecidedAt = ev.CreatedAt.UTC().Format(time.RFC3339)
			}
			if view.CreatedAt == "" {
				view.CreatedAt = createdAt[ev.PromiseID]
			}
		}
	}
	open := map[string]*PromiseView{}
	for _, ev := range ordered {
		view := states[ev.PromiseID]
		if view == nil || view.State != PromiseOpen {
			continue
		}
		open[ev.StudentID] = view
	}
	return open
}

func dueByStudent(dues []StudentDue, studentID string) ([]StudentDue, bool) {
	var out []StudentDue
	for _, due := range dues {
		if strings.TrimSpace(due.StudentID) == studentID && due.AmountMinor > 0 {
			out = append(out, due)
		}
	}
	return out, len(out) > 0
}

func oldestDue(dues []StudentDue) time.Time {
	var oldest time.Time
	for _, due := range dues {
		if due.OldestDueOn.IsZero() {
			continue
		}
		if oldest.IsZero() || due.OldestDueOn.Before(oldest) {
			oldest = due.OldestDueOn
		}
	}
	return oldest
}

// RecordStage appends the next ladder step for one student. A repeated
// operation id returns the stored event and writes nothing new.
func (s *Service) RecordStage(ctx context.Context, tenantID, branchID, actorID string, in StageInput) (StageEvent, bool, error) {
	if s == nil || s.Store == nil {
		return StageEvent{}, false, ErrStoreClosed
	}
	tenant, branch, actor, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return StageEvent{}, false, err
	}
	opID := strings.TrimSpace(in.OperationID)
	studentID := strings.TrimSpace(in.StudentID)
	stage := strings.TrimSpace(in.Stage)
	if opID == "" || studentID == "" || !validStage(stage) {
		return StageEvent{}, false, fmt.Errorf("%w: operationId, studentId and a valid stage are required", ErrInvalid)
	}
	message := strings.TrimSpace(in.Message)
	if message == "" {
		message, err = DefaultMessage(stage)
		if err != nil {
			return StageEvent{}, false, err
		}
	}
	if err := ValidateTone(message); err != nil {
		return StageEvent{}, false, err
	}

	events, err := s.Store.ListStageEvents(ctx, tenant, branch)
	if err != nil {
		return StageEvent{}, false, err
	}
	for _, ev := range events {
		if ev.OperationID != opID {
			continue
		}
		if ev.StudentID == studentID && ev.Stage == stage && ev.Message == message {
			return ev, true, nil
		}
		return StageEvent{}, false, ErrOperationConflict
	}

	dues, err := s.Store.LoadDues(ctx, tenant, branch)
	if err != nil {
		return StageEvent{}, false, err
	}
	studentDues, ok := dueByStudent(dues, studentID)
	if !ok {
		return StageEvent{}, false, ErrNoDues
	}
	now := s.NowTime()
	days := DaysOverdue(now, oldestDue(studentDues))
	if days < 1 {
		return StageEvent{}, false, ErrNoDues
	}
	current := ""
	for _, ev := range events {
		if ev.StudentID != studentID {
			continue
		}
		if ev.Stage == stage {
			return StageEvent{}, false, ErrStageAlready
		}
		if stageRank(ev.Stage) > stageRank(current) {
			current = ev.Stage
		}
	}
	if NextStage(current, days) != stage {
		return StageEvent{}, false, ErrStageSkipped
	}
	familyID := strings.TrimSpace(studentDues[0].FamilyID)
	if familyID == "" {
		familyID = "student:" + studentID
	}
	ev := StageEvent{
		ID:          newUUID(),
		StudentID:   studentID,
		FamilyID:    familyID,
		Stage:       stage,
		Message:     message,
		OperationID: opID,
		ActorID:     actor,
		CreatedAt:   now,
	}
	saved, created, err := s.Store.AppendStageEvent(ctx, tenant, branch, ev)
	if err != nil {
		return StageEvent{}, false, err
	}
	if !created {
		if saved.StudentID == studentID && saved.Stage == stage && saved.Message == message {
			return saved, true, nil
		}
		return StageEvent{}, false, ErrOperationConflict
	}
	return saved, false, nil
}

// CreatePromise appends an open promise-to-pay for a student with overdue dues.
func (s *Service) CreatePromise(ctx context.Context, tenantID, branchID, actorID string, in PromiseInput) (PromiseView, bool, error) {
	if s == nil || s.Store == nil {
		return PromiseView{}, false, ErrStoreClosed
	}
	tenant, branch, actor, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return PromiseView{}, false, err
	}
	opID := strings.TrimSpace(in.OperationID)
	studentID := strings.TrimSpace(in.StudentID)
	currency := normalizeCurrency(in.Currency)
	if opID == "" || studentID == "" || !validCurrency(currency) || in.AmountMinor <= 0 {
		return PromiseView{}, false, fmt.Errorf("%w: operationId, studentId, currency and a positive amountMinor are required", ErrInvalid)
	}
	note := strings.TrimSpace(in.Note)
	promisedOn, err := time.Parse("2006-01-02", strings.TrimSpace(in.PromisedOn))
	if err != nil {
		return PromiseView{}, false, fmt.Errorf("%w: promisedOn must be YYYY-MM-DD", ErrInvalid)
	}
	promisedDay := promisedOn.UTC().Format("2006-01-02")

	promises, err := s.Store.ListPromiseEvents(ctx, tenant, branch)
	if err != nil {
		return PromiseView{}, false, err
	}
	for _, ev := range promises {
		if ev.OperationID != opID {
			continue
		}
		if ev.StudentID == studentID && normalizeCurrency(ev.Currency) == currency &&
			ev.AmountMinor == in.AmountMinor &&
			ev.PromisedOn.UTC().Format("2006-01-02") == promisedDay && ev.Note == note {
			return promiseViewFor(promises, ev.PromiseID), true, nil
		}
		return PromiseView{}, false, ErrOperationConflict
	}

	dues, err := s.Store.LoadDues(ctx, tenant, branch)
	if err != nil {
		return PromiseView{}, false, err
	}
	studentDues, ok := dueByStudent(dues, studentID)
	if !ok {
		return PromiseView{}, false, ErrNoDues
	}
	now := s.NowTime()
	if DaysOverdue(now, oldestDue(studentDues)) < 1 {
		return PromiseView{}, false, ErrNoDues
	}
	var due *StudentDue
	for i := range studentDues {
		if normalizeCurrency(studentDues[i].Currency) == currency {
			due = &studentDues[i]
			break
		}
	}
	if due == nil {
		return PromiseView{}, false, fmt.Errorf("%w: no overdue balance in %s", ErrNoDues, currency)
	}
	if in.AmountMinor > due.AmountMinor {
		return PromiseView{}, false, ErrPromiseAmount
	}
	today := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
	if promisedOn.UTC().Before(today) {
		return PromiseView{}, false, fmt.Errorf("%w: promisedOn cannot be in the past", ErrInvalid)
	}
	if note != "" {
		if err := ValidateTone(note); err != nil {
			return PromiseView{}, false, err
		}
	}
	open := promiseStateByStudent(promises)
	if open[studentID] != nil {
		return PromiseView{}, false, ErrPromiseOpen
	}
	familyID := strings.TrimSpace(due.FamilyID)
	if familyID == "" {
		familyID = "student:" + studentID
	}
	ev := PromiseEvent{
		PromiseID:   newUUID(),
		StudentID:   studentID,
		FamilyID:    familyID,
		Kind:        PromiseKindCreated,
		AmountMinor: in.AmountMinor,
		Currency:    currency,
		PromisedOn:  time.Date(promisedOn.Year(), promisedOn.Month(), promisedOn.Day(), 0, 0, 0, 0, time.UTC),
		Note:        note,
		OperationID: opID,
		ActorID:     actor,
		CreatedAt:   now,
	}
	saved, created, err := s.Store.AppendPromiseEvent(ctx, tenant, branch, ev)
	if err != nil {
		return PromiseView{}, false, err
	}
	all := append(promises, saved)
	if !created {
		for _, existing := range promises {
			if existing.OperationID == opID {
				if existing.StudentID == ev.StudentID && normalizeCurrency(existing.Currency) == currency && existing.AmountMinor == ev.AmountMinor {
					return promiseViewFor(all, saved.PromiseID), true, nil
				}
				return PromiseView{}, false, ErrOperationConflict
			}
		}
		return PromiseView{}, false, ErrOperationConflict
	}
	return promiseViewFor(all, saved.PromiseID), false, nil
}

// DecidePromise closes an open promise-to-pay as kept, broken or cancelled.
// Decisions are one-way and appended; a retry with the same operation id
// returns the stored decision.
func (s *Service) DecidePromise(ctx context.Context, tenantID, branchID, actorID, promiseID string, in PromiseDecision) (PromiseView, bool, error) {
	if s == nil || s.Store == nil {
		return PromiseView{}, false, ErrStoreClosed
	}
	tenant, branch, actor, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return PromiseView{}, false, err
	}
	opID := strings.TrimSpace(in.OperationID)
	decision := strings.TrimSpace(in.Decision)
	id := strings.TrimSpace(promiseID)
	if opID == "" || id == "" || !validDecision(decision) {
		return PromiseView{}, false, fmt.Errorf("%w: operationId and a valid decision are required", ErrInvalid)
	}
	note := strings.TrimSpace(in.Note)
	if decision == PromiseBroken && note == "" {
		return PromiseView{}, false, fmt.Errorf("%w: a reason is required when a promise is marked broken", ErrInvalid)
	}
	if note != "" {
		if err := ValidateTone(note); err != nil {
			return PromiseView{}, false, err
		}
	}
	promises, err := s.Store.ListPromiseEvents(ctx, tenant, branch)
	if err != nil {
		return PromiseView{}, false, err
	}
	var creation *PromiseEvent
	for i := range promises {
		ev := promises[i]
		if ev.OperationID == opID {
			if ev.PromiseID == id && ev.Kind == decision && ev.Note == note {
				return promiseViewFor(promises, id), true, nil
			}
			return PromiseView{}, false, ErrOperationConflict
		}
		if ev.PromiseID == id && ev.Kind == PromiseKindCreated {
			copyEv := ev
			creation = &copyEv
		}
	}
	if creation == nil {
		return PromiseView{}, false, ErrPromiseNotFound
	}
	state := PromiseOpen
	for _, ev := range promises {
		if ev.PromiseID == id && ev.Kind != PromiseKindCreated {
			state = ev.Kind
		}
	}
	if state != PromiseOpen {
		return PromiseView{}, false, ErrPromiseDecided
	}
	now := s.NowTime()
	ev := PromiseEvent{
		PromiseID:   id,
		StudentID:   creation.StudentID,
		FamilyID:    creation.FamilyID,
		Kind:        decision,
		AmountMinor: creation.AmountMinor,
		Currency:    creation.Currency,
		PromisedOn:  creation.PromisedOn,
		Note:        note,
		OperationID: opID,
		ActorID:     actor,
		CreatedAt:   now,
	}
	saved, created, err := s.Store.AppendPromiseEvent(ctx, tenant, branch, ev)
	if err != nil {
		return PromiseView{}, false, err
	}
	all := append(promises, saved)
	if !created {
		for _, existing := range promises {
			if existing.OperationID == opID && existing.PromiseID == id && existing.Kind == decision {
				return promiseViewFor(all, id), true, nil
			}
		}
		return PromiseView{}, false, ErrPromiseDecided
	}
	return promiseViewFor(all, id), false, nil
}

func validDecision(value string) bool {
	return value == PromiseKept || value == PromiseBroken || value == PromiseCancelled
}

func promiseViewFor(events []PromiseEvent, promiseID string) PromiseView {
	var out PromiseView
	var base *PromiseEvent
	var terminal *PromiseEvent
	for i := range events {
		ev := events[i]
		if ev.PromiseID != promiseID {
			continue
		}
		if ev.Kind == PromiseKindCreated {
			if base == nil {
				copyEv := ev
				base = &copyEv
			}
			continue
		}
		if terminal == nil || !ev.CreatedAt.Before(terminal.CreatedAt) {
			copyEv := ev
			terminal = &copyEv
		}
	}
	if base == nil {
		return out
	}
	out = PromiseView{
		PromiseID:   base.PromiseID,
		StudentID:   base.StudentID,
		FamilyID:    base.FamilyID,
		AmountMinor: base.AmountMinor,
		Currency:    normalizeCurrency(base.Currency),
		PromisedOn:  base.PromisedOn.UTC().Format("2006-01-02"),
		State:       PromiseOpen,
	}
	if !base.CreatedAt.IsZero() {
		out.CreatedAt = base.CreatedAt.UTC().Format(time.RFC3339)
	}
	if terminal != nil {
		out.State = terminal.Kind
		out.Note = terminal.Note
		if !terminal.CreatedAt.IsZero() {
			out.DecidedAt = terminal.CreatedAt.UTC().Format(time.RFC3339)
		}
	}
	return out
}

// StageEventViewOf converts a stored stage event to the API shape.
func StageEventViewOf(ev StageEvent) StageEventView {
	return StageEventView{
		ID:          ev.ID,
		StudentID:   ev.StudentID,
		FamilyID:    ev.FamilyID,
		Stage:       ev.Stage,
		Message:     ev.Message,
		OperationID: ev.OperationID,
		CreatedAt:   ev.CreatedAt.UTC().Format(time.RFC3339),
	}
}
