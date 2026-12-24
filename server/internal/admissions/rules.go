package admissions

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode"
)

// FAM-02 (A-06, A-07, A-08, A-11): document checklist and OCR confirmation,
// editable merit rules with blind marking and publication, seat capacity with
// timed waitlist offers, and duplicate/fraud screening.

var (
	ErrUnconfirmed = errors.New("admissions: every extracted field must be confirmed by a person")
	ErrNoSeat      = errors.New("admissions: no seat is available")
)

// RulesState is the branch-scoped rules document persisted by a RulesStore.
type RulesState struct {
	Version        int64             `json:"version"`
	Documents      []DocumentRecord  `json:"documents,omitempty"`
	MeritRule      MeritRule         `json:"meritRule"`
	PublishedMerit []PublishedMerit  `json:"publishedMerit,omitempty"`
	Capacities     map[string]int    `json:"capacities,omitempty"`
	Waitlist       []WaitlistEntry   `json:"waitlist,omitempty"`
	SchoolNotes    []SchoolNote      `json:"schoolNotes,omitempty"`
	Screenings     []ScreeningResult `json:"screenings,omitempty"`
	ApplicantDobs  map[string]string `json:"applicantDobs,omitempty"`
	Audit          []RuleAudit       `json:"audit,omitempty"`
}

// RulesStore persists the rules document per tenant and branch.
type RulesStore interface {
	LoadRules(ctx context.Context, tenantID, branchID string) (RulesState, error)
	SaveRules(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state RulesState) (RulesState, error)
}

// RuleAudit is one append-only rules audit event.
type RuleAudit struct {
	ID        string    `json:"id"`
	Action    string    `json:"action"`
	Actor     string    `json:"actor"`
	SubjectID string    `json:"subjectId,omitempty"`
	Detail    string    `json:"detail,omitempty"`
	At        time.Time `json:"at"`
}

// OcrField is one OCR proposal. A person must confirm every field before it is
// stored as an accepted document value.
type OcrField struct {
	Field      string `json:"field"`
	Value      string `json:"value"`
	Confidence int    `json:"confidence"`
	Confirmed  bool   `json:"confirmed"`
}

// DocumentRecord is an accepted applicant document (metadata and OCR values,
// never the file bytes).
type DocumentRecord struct {
	ID          string     `json:"id"`
	EnquiryID   string     `json:"enquiryId"`
	Kind        string     `json:"kind"`
	FileName    string     `json:"fileName"`
	FileHash    string     `json:"fileHash"`
	OcrFields   []OcrField `json:"ocrFields"`
	Checked     bool       `json:"checked"`
	ConfirmedBy string     `json:"confirmedBy"`
	ConfirmedAt time.Time  `json:"confirmedAt"`
	OperationID string     `json:"operationId,omitempty"`
}

// DocumentInput is the confirm-document body.
type DocumentInput struct {
	BranchID    string     `json:"branchId"`
	Kind        string     `json:"kind"`
	FileName    string     `json:"fileName"`
	FileHash    string     `json:"fileHash"`
	OcrFields   []OcrField `json:"ocrFields"`
	Checked     bool       `json:"checked"`
	OperationID string     `json:"operationId"`
}

// ChecklistItem is one required document kind and whether it is present.
type ChecklistItem struct {
	Kind    string `json:"kind"`
	Present bool   `json:"present"`
}

// DocumentChecklist is the A-06 checklist and accepted documents for an enquiry.
type DocumentChecklist struct {
	EnquiryID string           `json:"enquiryId"`
	Items     []ChecklistItem  `json:"items"`
	Documents []DocumentRecord `json:"documents"`
	Complete  bool             `json:"complete"`
}

var requiredDocumentKinds = []string{"cnic_front", "cnic_back", "b_form", "birth_certificate", "photograph"}

var validDocumentKinds = map[string]bool{
	"cnic_front": true, "cnic_back": true, "b_form": true, "birth_certificate": true,
	"photograph": true, "previous_school_certificate": true, "other": true,
}

func (s *Service) rulesStore() (RulesStore, error) {
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	rs, ok := s.Store.(RulesStore)
	if !ok {
		return nil, ErrStore
	}
	return rs, nil
}

func (s *Service) loadRules(ctx context.Context, tenantID, branchID string) (RulesStore, RulesState, error) {
	rs, err := s.rulesStore()
	if err != nil {
		return nil, RulesState{}, err
	}
	state, err := rs.LoadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, RulesState{}, err
	}
	state.MeritRule = normaliseMeritRule(state.MeritRule)
	if state.Capacities == nil {
		state.Capacities = map[string]int{}
	}
	return rs, state, nil
}

func (s *Service) saveRules(ctx context.Context, rs RulesStore, tenantID, branchID, actorID string, expected int64, state RulesState) (RulesState, error) {
	state.Version = expected + 1
	saved, err := rs.SaveRules(ctx, tenantID, branchID, actorID, expected, state)
	if err != nil {
		return RulesState{}, err
	}
	saved.MeritRule = normaliseMeritRule(saved.MeritRule)
	return saved, nil
}

func (s *Service) audit(state *RulesState, actor, action, subject, detail string) {
	state.Audit = append(state.Audit, RuleAudit{
		ID: newID(), Action: action, Actor: strings.TrimSpace(actor), SubjectID: subject,
		Detail: detail, At: s.now(),
	})
}

// ConfirmDocument stores an accepted document after a person has checked every
// OCR field. Unconfirmed proposals are refused, not silently accepted.
func (s *Service) ConfirmDocument(ctx context.Context, tenantID, branchID, actorID, enquiryID string, in DocumentInput) (DocumentRecord, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return DocumentRecord{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return DocumentRecord{}, err
	}
	enquiry, err := s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return DocumentRecord{}, err
	}
	kind := strings.ToLower(strings.TrimSpace(in.Kind))
	if !validDocumentKinds[kind] {
		return DocumentRecord{}, fmt.Errorf("%w: unknown document kind", ErrInvalid)
	}
	hash := strings.ToLower(strings.TrimSpace(in.FileHash))
	if len(hash) < 16 || len(hash) > 128 {
		return DocumentRecord{}, fmt.Errorf("%w: file hash is required", ErrInvalid)
	}
	for _, r := range hash {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f')) {
			return DocumentRecord{}, fmt.Errorf("%w: file hash must be hex", ErrInvalid)
		}
	}
	name := strings.TrimSpace(in.FileName)
	if name == "" || len(name) > 260 {
		return DocumentRecord{}, fmt.Errorf("%w: file name is required", ErrInvalid)
	}
	if !in.Checked {
		return DocumentRecord{}, ErrUnconfirmed
	}
	fields := make([]OcrField, 0, len(in.OcrFields))
	for _, f := range in.OcrFields {
		key := strings.TrimSpace(f.Field)
		if key == "" || len(key) > 80 {
			return DocumentRecord{}, fmt.Errorf("%w: OCR field name is required", ErrInvalid)
		}
		if f.Confidence < 0 || f.Confidence > 100 {
			return DocumentRecord{}, fmt.Errorf("%w: confidence must be 0 to 100", ErrInvalid)
		}
		if !f.Confirmed {
			return DocumentRecord{}, ErrUnconfirmed
		}
		fields = append(fields, OcrField{Field: key, Value: strings.TrimSpace(f.Value), Confidence: f.Confidence, Confirmed: true})
	}
	op := strings.TrimSpace(in.OperationID)
	for _, existing := range state.Documents {
		if op != "" && existing.OperationID == op {
			if existing.EnquiryID != enquiry.ID || existing.Kind != kind || existing.FileHash != hash || existing.FileName != name || !sameOcrFields(existing.OcrFields, fields) {
				return DocumentRecord{}, ErrOperationConflict
			}
			return existing, nil
		}
	}
	now := s.now()
	rec := DocumentRecord{
		ID: newID(), EnquiryID: enquiry.ID, Kind: kind, FileName: name, FileHash: hash,
		OcrFields: fields, Checked: true, ConfirmedBy: strings.TrimSpace(actorID), ConfirmedAt: now,
		OperationID: op,
	}
	state.Documents = append(state.Documents, rec)
	s.audit(&state, actorID, "document.confirmed", enquiry.ID, kind)
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return DocumentRecord{}, err
	}
	return rec, nil
}

func sameOcrFields(a, b []OcrField) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

// Documents returns the A-06 checklist for one enquiry.
func (s *Service) Documents(ctx context.Context, tenantID, branchID, enquiryID string) (DocumentChecklist, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return DocumentChecklist{}, err
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return DocumentChecklist{}, err
	}
	enquiry, err := s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return DocumentChecklist{}, err
	}
	present := map[string]bool{}
	docs := make([]DocumentRecord, 0)
	for _, d := range state.Documents {
		if d.EnquiryID == enquiry.ID {
			docs = append(docs, d)
			present[d.Kind] = true
		}
	}
	items := make([]ChecklistItem, 0, len(requiredDocumentKinds))
	complete := true
	for _, kind := range requiredDocumentKinds {
		ok := present[kind]
		if !ok {
			complete = false
		}
		items = append(items, ChecklistItem{Kind: kind, Present: ok})
	}
	return DocumentChecklist{EnquiryID: enquiry.ID, Items: items, Documents: docs, Complete: complete}, nil
}

// MeritRule controls the merit formula and blind-marking option (A-07).
// Weights are percentages out of 100. The total is a 200-point weighted total
// so the default 50/50 rule keeps the FAM-01 sum-of-averages scale.
type MeritRule struct {
	TestWeight      int       `json:"testWeight"`
	InterviewWeight int       `json:"interviewWeight"`
	TieBreak        string    `json:"tieBreak"`
	BlindMarking    bool      `json:"blindMarking"`
	Revision        int64     `json:"revision"`
	UpdatedBy       string    `json:"updatedBy,omitempty"`
	UpdatedAt       time.Time `json:"updatedAt,omitempty"`
	PublishedAt     time.Time `json:"publishedAt,omitempty"`
	PublishedBy     string    `json:"publishedBy,omitempty"`
}

func normaliseMeritRule(r MeritRule) MeritRule {
	if r.TestWeight == 0 && r.InterviewWeight == 0 {
		r.TestWeight = 50
		r.InterviewWeight = 50
	}
	if strings.TrimSpace(r.TieBreak) == "" {
		r.TieBreak = "name_reference"
	}
	if r.Revision == 0 {
		r.Revision = 1
	}
	return r
}

func validateMeritRule(r MeritRule) error {
	if r.TestWeight < 0 || r.InterviewWeight < 0 || r.TestWeight > 100 || r.InterviewWeight > 100 {
		return fmt.Errorf("%w: weights must be 0 to 100", ErrInvalid)
	}
	if r.TestWeight+r.InterviewWeight != 100 {
		return fmt.Errorf("%w: weights must add up to 100", ErrInvalid)
	}
	switch r.TieBreak {
	case "name_reference", "test_score", "interview_score", "reference":
	default:
		return fmt.Errorf("%w: unknown tie-break rule", ErrInvalid)
	}
	return nil
}

// MeritRule returns the current branch rule.
func (s *Service) MeritRule(ctx context.Context, tenantID, branchID string) (MeritRule, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return MeritRule{}, err
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return MeritRule{}, err
	}
	return state.MeritRule, nil
}

// SaveMeritRule updates the editable merit formula. Published snapshots stay
// unchanged; a new publication is needed to show the new rule to parents.
func (s *Service) SaveMeritRule(ctx context.Context, tenantID, branchID, actorID string, in MeritRule) (MeritRule, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return MeritRule{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return MeritRule{}, err
	}
	in.TestWeight = clampWeight(in.TestWeight)
	in.InterviewWeight = clampWeight(in.InterviewWeight)
	in.TieBreak = strings.ToLower(strings.TrimSpace(in.TieBreak))
	if err := validateMeritRule(in); err != nil {
		return MeritRule{}, err
	}
	now := s.now()
	rule := MeritRule{
		TestWeight: in.TestWeight, InterviewWeight: in.InterviewWeight,
		TieBreak: in.TieBreak, BlindMarking: in.BlindMarking,
		Revision: state.MeritRule.Revision + 1, UpdatedBy: strings.TrimSpace(actorID), UpdatedAt: now,
	}
	state.MeritRule = rule
	s.audit(&state, actorID, "merit_rule.saved", "", fmt.Sprintf("weights %d/%d tie-break %s blind=%t", rule.TestWeight, rule.InterviewWeight, rule.TieBreak, rule.BlindMarking))
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return MeritRule{}, err
	}
	return rule, nil
}

func clampWeight(v int) int {
	if v < 0 {
		return 0
	}
	if v > 100 {
		return 100
	}
	return v
}

// PublishedMerit is an immutable published merit list snapshot.
type PublishedMerit struct {
	Version     int64      `json:"version"`
	PublishedBy string     `json:"publishedBy"`
	PublishedAt time.Time  `json:"publishedAt"`
	Rule        MeritRule  `json:"rule"`
	Rows        []MeritRow `json:"rows"`
}

// PublishMerit computes and appends a published merit snapshot with an audit
// event. Earlier snapshots stay readable.
func (s *Service) PublishMerit(ctx context.Context, tenantID, branchID, actorID string) (PublishedMerit, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return PublishedMerit{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return PublishedMerit{}, err
	}
	rows, err := s.meritWithRule(ctx, tenantID, branchID, state.MeritRule, true)
	if err != nil {
		return PublishedMerit{}, err
	}
	now := s.now()
	rule := state.MeritRule
	rule.PublishedAt = now
	rule.PublishedBy = strings.TrimSpace(actorID)
	state.MeritRule = rule
	snapshot := PublishedMerit{
		Version: int64(len(state.PublishedMerit) + 1), PublishedBy: strings.TrimSpace(actorID),
		PublishedAt: now, Rule: rule, Rows: rows,
	}
	state.PublishedMerit = append(state.PublishedMerit, snapshot)
	s.audit(&state, actorID, "merit_published", "", fmt.Sprintf("version %d with %d rows", snapshot.Version, len(rows)))
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return PublishedMerit{}, err
	}
	return snapshot, nil
}

// PublishedMerit returns the latest published snapshot, if any.
func (s *Service) PublishedMerit(ctx context.Context, tenantID, branchID string) (*PublishedMerit, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	if len(state.PublishedMerit) == 0 {
		return nil, nil
	}
	last := state.PublishedMerit[len(state.PublishedMerit)-1]
	return &last, nil
}

func (s *Service) meritWithRule(ctx context.Context, tenantID, branchID string, rule MeritRule, reveal bool) ([]MeritRow, error) {
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return nil, err
	}
	byID := make(map[string]Enquiry, len(enquiries))
	for _, e := range enquiries {
		byID[e.ID] = e
	}
	type agg struct{ testSum, testN, intvSum, intvN int }
	stats := map[string]*agg{}
	for id := range byID {
		scores, err := s.Store.ListScores(ctx, tenantID, branchID, id)
		if err != nil {
			return nil, err
		}
		for _, sc := range scores {
			a := stats[id]
			if a == nil {
				a = &agg{}
				stats[id] = a
			}
			if sc.Kind == "test" {
				a.testSum += sc.ScoreX100
				a.testN++
			} else {
				a.intvSum += sc.ScoreX100
				a.intvN++
			}
		}
	}
	out := make([]MeritRow, 0, len(stats))
	for id, a := range stats {
		e := byID[id]
		if e.Stage == StageLost {
			continue
		}
		row := MeritRow{EnquiryID: id, Reference: e.Reference, ChildName: e.ChildName, ClassLabel: e.ClassLabel}
		if a.testN > 0 {
			row.TestAvgX100 = a.testSum / a.testN
		}
		if a.intvN > 0 {
			row.InterviewAvgX100 = a.intvSum / a.intvN
		}
		row.Entries = a.testN + a.intvN
		row.TotalX100 = (row.TestAvgX100*rule.TestWeight + row.InterviewAvgX100*rule.InterviewWeight) * 2 / 100
		if rule.BlindMarking && !reveal {
			row.Blind = true
			row.ChildName = "Candidate " + e.Reference
		}
		out = append(out, row)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].TotalX100 != out[j].TotalX100 {
			return out[i].TotalX100 > out[j].TotalX100
		}
		switch rule.TieBreak {
		case "test_score":
			if out[i].TestAvgX100 != out[j].TestAvgX100 {
				return out[i].TestAvgX100 > out[j].TestAvgX100
			}
		case "interview_score":
			if out[i].InterviewAvgX100 != out[j].InterviewAvgX100 {
				return out[i].InterviewAvgX100 > out[j].InterviewAvgX100
			}
		case "reference":
			if out[i].Reference != out[j].Reference {
				return out[i].Reference < out[j].Reference
			}
		default:
			if out[i].ChildName != out[j].ChildName {
				return out[i].ChildName < out[j].ChildName
			}
		}
		if out[i].Reference != out[j].Reference {
			return out[i].Reference < out[j].Reference
		}
		return out[i].EnquiryID < out[j].EnquiryID
	})
	return out, nil
}

// WaitlistEntry is one queue entry with a timed offer (A-08).
type WaitlistEntry struct {
	ID          string     `json:"id"`
	EnquiryID   string     `json:"enquiryId"`
	Reference   string     `json:"reference"`
	ChildName   string     `json:"childName"`
	ClassLabel  string     `json:"classLabel"`
	Status      string     `json:"status"`
	CreatedAt   time.Time  `json:"createdAt"`
	OfferedAt   *time.Time `json:"offeredAt,omitempty"`
	ExpiresAt   *time.Time `json:"expiresAt,omitempty"`
	AcceptedAt  *time.Time `json:"acceptedAt,omitempty"`
	UpdatedAt   time.Time  `json:"updatedAt"`
	OperationID string     `json:"operationId,omitempty"`
}

// SeatSummary is the live seat counter for one class.
type SeatSummary struct {
	ClassLabel string          `json:"classLabel"`
	Capacity   int             `json:"capacity"`
	Occupied   int             `json:"occupied"`
	Available  int             `json:"available"`
	Waitlist   []WaitlistEntry `json:"waitlist"`
}

// SeatCapacityInput sets the seats for a class.
type SeatCapacityInput struct {
	BranchID   string `json:"branchId"`
	ClassLabel string `json:"classLabel"`
	Seats      int    `json:"seats"`
}

// WaitlistInput adds an enquiry to a class waitlist.
type WaitlistInput struct {
	BranchID    string `json:"branchId"`
	EnquiryID   string `json:"enquiryId"`
	OperationID string `json:"operationId,omitempty"`
}

const offerWindow = 24 * time.Hour

// processWaitlist expires timed offers and promotes waiting entries while a
// seat is free. It mutates state and reports whether anything changed.
func (s *Service) processWaitlist(state *RulesState, enquiries []Enquiry, actor string, now time.Time) bool {
	changed := false
	// Expire offers whose window has ended.
	for i := range state.Waitlist {
		w := &state.Waitlist[i]
		if w.Status == "offered" && w.ExpiresAt != nil && !now.Before(*w.ExpiresAt) {
			w.Status = "expired"
			w.UpdatedAt = now
			s.audit(state, actor, "waitlist.offer_expired", w.EnquiryID, w.ClassLabel)
			changed = true
		}
	}
	classes := make([]string, 0, len(state.Capacities))
	for c := range state.Capacities {
		classes = append(classes, c)
	}
	sort.Strings(classes)
	for _, class := range classes {
		capacity := state.Capacities[class]
		// If capacity was lowered, withdraw newest live offers that no longer fit.
		for len(seatOccupied(*state, enquiries, class, "")) > capacity {
			victim := -1
			for i := len(state.Waitlist) - 1; i >= 0; i-- {
				w := state.Waitlist[i]
				if w.ClassLabel == class && w.Status == "offered" {
					victim = i
					break
				}
			}
			if victim < 0 {
				break
			}
			state.Waitlist[victim].Status = "expired"
			state.Waitlist[victim].UpdatedAt = now
			s.audit(state, actor, "waitlist.offer_withdrawn", state.Waitlist[victim].EnquiryID, class)
			changed = true
		}
		for {
			if len(seatOccupied(*state, enquiries, class, "")) >= capacity {
				break
			}
			next := -1
			for i, w := range state.Waitlist {
				if w.ClassLabel == class && w.Status == "waiting" {
					next = i
					break
				}
			}
			if next < 0 {
				break
			}
			offered := now
			expires := now.Add(offerWindow)
			state.Waitlist[next].Status = "offered"
			state.Waitlist[next].OfferedAt = &offered
			state.Waitlist[next].ExpiresAt = &expires
			state.Waitlist[next].UpdatedAt = now
			s.audit(state, actor, "waitlist.offered", state.Waitlist[next].EnquiryID,
				fmt.Sprintf("expires %s", expires.Format(time.RFC3339)))
			changed = true
		}
	}
	return changed
}

func seatOccupied(state RulesState, enquiries []Enquiry, class, skipEntryID string) map[string]bool {
	occupied := map[string]bool{}
	for _, e := range enquiries {
		if e.ClassLabel == class && (e.Stage == StageAdmission || e.Stage == StageFeePaid) {
			occupied[e.ID] = true
		}
	}
	byID := make(map[string]Enquiry, len(enquiries))
	for _, e := range enquiries {
		byID[e.ID] = e
	}
	for _, w := range state.Waitlist {
		if w.ClassLabel != class || w.ID == skipEntryID {
			continue
		}
		if w.Status == "offered" {
			occupied[w.EnquiryID] = true
		} else if w.Status == "accepted" {
			if e, ok := byID[w.EnquiryID]; !ok || (e.Stage != StageLost && e.Stage != StageAdmission && e.Stage != StageFeePaid) {
				occupied[w.EnquiryID] = true
			}
		}
	}
	return occupied
}

func (s *Service) seatSummaries(state RulesState, enquiries []Enquiry) []SeatSummary {
	classes := map[string]bool{}
	for c := range state.Capacities {
		classes[c] = true
	}
	for _, e := range enquiries {
		if e.ClassLabel != "" {
			classes[e.ClassLabel] = true
		}
	}
	for _, w := range state.Waitlist {
		if w.ClassLabel != "" {
			classes[w.ClassLabel] = true
		}
	}
	names := make([]string, 0, len(classes))
	for c := range classes {
		names = append(names, c)
	}
	sort.Strings(names)
	out := make([]SeatSummary, 0, len(names))
	for _, class := range names {
		occupied := seatOccupied(state, enquiries, class, "")
		wl := make([]WaitlistEntry, 0)
		for _, w := range state.Waitlist {
			if w.ClassLabel == class {
				wl = append(wl, w)
			}
		}
		capacity := state.Capacities[class]
		available := capacity - len(occupied)
		if available < 0 {
			available = 0
		}
		out = append(out, SeatSummary{ClassLabel: class, Capacity: capacity, Occupied: len(occupied), Available: available, Waitlist: wl})
	}
	return out
}

// Seats returns live seat counters after expiring offers and promoting waiters.
func (s *Service) Seats(ctx context.Context, tenantID, branchID, actorID string) ([]SeatSummary, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return nil, err
	}
	now := s.now()
	if s.processWaitlist(&state, enquiries, actorID, now) {
		if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
			return nil, err
		}
	}
	return s.seatSummaries(state, enquiries), nil
}

// SetSeatCapacity sets seats per class and then promotes waiters.
func (s *Service) SetSeatCapacity(ctx context.Context, tenantID, branchID, actorID string, in SeatCapacityInput) (SeatSummary, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return SeatSummary{}, err
	}
	class := strings.TrimSpace(in.ClassLabel)
	if class == "" || len(class) > 80 || in.Seats < 0 || in.Seats > 10000 {
		return SeatSummary{}, fmt.Errorf("%w: class and a seat count from 0 to 10000 are required", ErrInvalid)
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return SeatSummary{}, err
	}
	if state.Capacities == nil {
		state.Capacities = map[string]int{}
	}
	state.Capacities[class] = in.Seats
	s.audit(&state, actorID, "seat_capacity.set", "", fmt.Sprintf("%s=%d", class, in.Seats))
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return SeatSummary{}, err
	}
	s.processWaitlist(&state, enquiries, actorID, s.now())
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return SeatSummary{}, err
	}
	for _, sum := range s.seatSummaries(state, enquiries) {
		if sum.ClassLabel == class {
			return sum, nil
		}
	}
	return SeatSummary{ClassLabel: class, Capacity: in.Seats}, nil
}

// AddToWaitlist queues an enquiry and auto-promotes it when a seat is free.
func (s *Service) AddToWaitlist(ctx context.Context, tenantID, branchID, actorID, enquiryID, operationID string) (WaitlistEntry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return WaitlistEntry{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return WaitlistEntry{}, err
	}
	enquiry, err := s.Store.GetEnquiry(ctx, tenantID, branchID, strings.TrimSpace(enquiryID))
	if err != nil {
		return WaitlistEntry{}, err
	}
	op := strings.TrimSpace(operationID)
	for _, w := range state.Waitlist {
		if op != "" && w.OperationID == op {
			if w.EnquiryID != enquiry.ID {
				return WaitlistEntry{}, ErrOperationConflict
			}
			return w, nil
		}
	}
	for _, w := range state.Waitlist {
		if w.EnquiryID == enquiry.ID && (w.Status == "waiting" || w.Status == "offered" || w.Status == "accepted") {
			return WaitlistEntry{}, fmt.Errorf("%w: enquiry is already on the waitlist", ErrConflict)
		}
	}
	now := s.now()
	entry := WaitlistEntry{
		ID: newID(), EnquiryID: enquiry.ID, Reference: enquiry.Reference, ChildName: enquiry.ChildName,
		ClassLabel: enquiry.ClassLabel, Status: "waiting", CreatedAt: now, UpdatedAt: now, OperationID: op,
	}
	state.Waitlist = append(state.Waitlist, entry)
	s.audit(&state, actorID, "waitlist.added", enquiry.ID, enquiry.ClassLabel)
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return WaitlistEntry{}, err
	}
	s.processWaitlist(&state, enquiries, actorID, now)
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return WaitlistEntry{}, err
	}
	for _, w := range state.Waitlist {
		if w.ID == entry.ID {
			return w, nil
		}
	}
	return entry, nil
}

// AcceptOffer accepts a live waitlist offer (reserves the seat).
func (s *Service) AcceptOffer(ctx context.Context, tenantID, branchID, actorID, entryID string) (WaitlistEntry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return WaitlistEntry{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return WaitlistEntry{}, err
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return WaitlistEntry{}, err
	}
	now := s.now()
	s.processWaitlist(&state, enquiries, actorID, now)
	idx := -1
	for i := range state.Waitlist {
		if state.Waitlist[i].ID == strings.TrimSpace(entryID) {
			idx = i
			break
		}
	}
	if idx < 0 {
		return WaitlistEntry{}, fmt.Errorf("%w: waitlist entry", ErrNotFound)
	}
	if state.Waitlist[idx].Status == "accepted" {
		return state.Waitlist[idx], nil
	}
	if state.Waitlist[idx].Status != "offered" {
		return WaitlistEntry{}, fmt.Errorf("%w: offer is %s", ErrInvalid, state.Waitlist[idx].Status)
	}
	class := state.Waitlist[idx].ClassLabel
	if len(seatOccupied(state, enquiries, class, state.Waitlist[idx].ID)) >= state.Capacities[class] {
		return WaitlistEntry{}, ErrNoSeat
	}
	state.Waitlist[idx].Status = "accepted"
	state.Waitlist[idx].AcceptedAt = &now
	state.Waitlist[idx].UpdatedAt = now
	s.audit(&state, actorID, "waitlist.accepted", state.Waitlist[idx].EnquiryID, state.Waitlist[idx].ClassLabel)
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return WaitlistEntry{}, err
	}
	return state.Waitlist[idx], nil
}

// DeclineOffer declines an offer; the seat is released and the next waiter is
// promoted immediately.
func (s *Service) DeclineOffer(ctx context.Context, tenantID, branchID, actorID, entryID string) (WaitlistEntry, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return WaitlistEntry{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return WaitlistEntry{}, err
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return WaitlistEntry{}, err
	}
	now := s.now()
	s.processWaitlist(&state, enquiries, actorID, now)
	idx := -1
	for i := range state.Waitlist {
		if state.Waitlist[i].ID == strings.TrimSpace(entryID) {
			idx = i
			break
		}
	}
	if idx < 0 {
		return WaitlistEntry{}, fmt.Errorf("%w: waitlist entry", ErrNotFound)
	}
	if state.Waitlist[idx].Status == "declined" {
		return state.Waitlist[idx], nil
	}
	if state.Waitlist[idx].Status != "offered" {
		return WaitlistEntry{}, fmt.Errorf("%w: offer is %s", ErrInvalid, state.Waitlist[idx].Status)
	}
	state.Waitlist[idx].Status = "declined"
	state.Waitlist[idx].UpdatedAt = now
	s.audit(&state, actorID, "waitlist.declined", state.Waitlist[idx].EnquiryID, state.Waitlist[idx].ClassLabel)
	s.processWaitlist(&state, enquiries, actorID, now)
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return WaitlistEntry{}, err
	}
	return state.Waitlist[idx], nil
}

// SchoolNote is a verified inter-school note about expulsion or dues (A-11).
type SchoolNote struct {
	ID            string    `json:"id"`
	ChildName     string    `json:"childName"`
	ChildDob      string    `json:"childDob,omitempty"`
	GuardianPhone string    `json:"guardianPhone,omitempty"`
	Kind          string    `json:"kind"`
	Detail        string    `json:"detail"`
	VerifiedBy    string    `json:"verifiedBy"`
	VerifiedAt    time.Time `json:"verifiedAt"`
}

// SchoolNoteInput adds a verified note.
type SchoolNoteInput struct {
	BranchID      string `json:"branchId"`
	ChildName     string `json:"childName"`
	ChildDob      string `json:"childDob"`
	GuardianPhone string `json:"guardianPhone"`
	Kind          string `json:"kind"`
	Detail        string `json:"detail"`
}

// AddSchoolNote stores a verified expulsion or dues note. Only a verified note
// from an admissions officer is accepted; the note is evidence for screening.
func (s *Service) AddSchoolNote(ctx context.Context, tenantID, branchID, actorID string, in SchoolNoteInput) (SchoolNote, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return SchoolNote{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return SchoolNote{}, err
	}
	kind := strings.ToLower(strings.TrimSpace(in.Kind))
	if kind != "expulsion" && kind != "dues" {
		return SchoolNote{}, fmt.Errorf("%w: note kind must be expulsion or dues", ErrInvalid)
	}
	name := strings.TrimSpace(in.ChildName)
	detail := strings.TrimSpace(in.Detail)
	if name == "" || len(name) > 200 || detail == "" || len(detail) > 1000 {
		return SchoolNote{}, fmt.Errorf("%w: child name and detail are required", ErrInvalid)
	}
	phone := strings.TrimSpace(in.GuardianPhone)
	if phone != "" {
		p, err := NormalizePhone(phone)
		if err != nil {
			return SchoolNote{}, fmt.Errorf("%w: guardian phone must be in +countrycode format", ErrInvalid)
		}
		phone = p
	}
	note := SchoolNote{
		ID: newID(), ChildName: name, ChildDob: normaliseDob(in.ChildDob), GuardianPhone: phone,
		Kind: kind, Detail: detail, VerifiedBy: strings.TrimSpace(actorID), VerifiedAt: s.now(),
	}
	state.SchoolNotes = append(state.SchoolNotes, note)
	s.audit(&state, actorID, "school_note.added", note.ID, kind)
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return SchoolNote{}, err
	}
	return note, nil
}

// ScreeningFlag is one fraud/duplicate finding.
type ScreeningFlag struct {
	Code              string   `json:"code"`
	Severity          string   `json:"severity"`
	Message           string   `json:"message"`
	Score             int      `json:"score,omitempty"`
	MatchedEnquiryIDs []string `json:"matchedEnquiryIds,omitempty"`
	Evidence          string   `json:"evidence,omitempty"`
}

// ScreeningInput screens an applicant. EnquiryID is optional; when supplied,
// missing fields are read from that enquiry and the result is stored.
type ScreeningInput struct {
	BranchID       string   `json:"branchId"`
	EnquiryID      string   `json:"enquiryId"`
	ChildName      string   `json:"childName"`
	ChildDob       string   `json:"childDob"`
	GuardianPhone  string   `json:"guardianPhone"`
	FamilyID       string   `json:"familyId"`
	Address        string   `json:"address"`
	DocumentHashes []string `json:"documentHashes"`
	OperationID    string   `json:"operationId,omitempty"`
}

// ScreeningResult is the advisory screening result. It never blocks a save.
type ScreeningResult struct {
	ID            string          `json:"id"`
	EnquiryID     string          `json:"enquiryId,omitempty"`
	ChildName     string          `json:"childName"`
	ChildDob      string          `json:"childDob,omitempty"`
	GuardianPhone string          `json:"guardianPhone,omitempty"`
	Flags         []ScreeningFlag `json:"flags"`
	RiskScore     int             `json:"riskScore"`
	CheckedBy     string          `json:"checkedBy"`
	CheckedAt     time.Time       `json:"checkedAt"`
	OperationID   string          `json:"operationId,omitempty"`
	InputHash     string          `json:"inputHash,omitempty"`
}

func normaliseDob(raw string) string {
	var b strings.Builder
	for _, r := range raw {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		}
	}
	digits := b.String()
	if len(digits) == 8 {
		return digits[0:4] + "-" + digits[4:6] + "-" + digits[6:8]
	}
	return digits
}

func normaliseName(raw string) string {
	var b strings.Builder
	lastSpace := true
	for _, r := range strings.ToLower(strings.TrimSpace(raw)) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
			lastSpace = false
		} else if !lastSpace {
			b.WriteRune(' ')
			lastSpace = true
		}
	}
	return strings.TrimSpace(b.String())
}

func levenshtein(a, b string) int {
	ar, br := []rune(a), []rune(b)
	if len(ar) == 0 {
		return len(br)
	}
	if len(br) == 0 {
		return len(ar)
	}
	prev := make([]int, len(br)+1)
	cur := make([]int, len(br)+1)
	for j := range prev {
		prev[j] = j
	}
	for i := 1; i <= len(ar); i++ {
		cur[0] = i
		for j := 1; j <= len(br); j++ {
			cost := 1
			if ar[i-1] == br[j-1] {
				cost = 0
			}
			cur[j] = min3(cur[j-1]+1, prev[j]+1, prev[j-1]+cost)
		}
		prev, cur = cur, prev
	}
	return prev[len(br)]
}

func min3(a, b, c int) int {
	if a < b {
		if a < c {
			return a
		}
		return c
	}
	if b < c {
		return b
	}
	return c
}

func nameSimilarity(a, b string) int {
	na, nb := normaliseName(a), normaliseName(b)
	if na == "" || nb == "" {
		return 0
	}
	if na == nb {
		return 100
	}
	maxLen := len([]rune(na))
	if l := len([]rune(nb)); l > maxLen {
		maxLen = l
	}
	if maxLen == 0 {
		return 0
	}
	d := levenshtein(na, nb)
	return (maxLen - d) * 100 / maxLen
}

// Screen runs A-11 duplicate and fraud screening and records the result as an
// advisory finding with an audit event. It never blocks creation.
func (s *Service) Screen(ctx context.Context, tenantID, branchID, actorID string, in ScreeningInput) (ScreeningResult, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return ScreeningResult{}, err
	}
	rs, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return ScreeningResult{}, err
	}
	enquiries, err := s.Store.ListEnquiries(ctx, tenantID, branchID, "")
	if err != nil {
		return ScreeningResult{}, err
	}
	var self Enquiry
	if id := strings.TrimSpace(in.EnquiryID); id != "" {
		self, err = s.Store.GetEnquiry(ctx, tenantID, branchID, id)
		if err != nil {
			return ScreeningResult{}, err
		}
		if strings.TrimSpace(in.ChildName) == "" {
			in.ChildName = self.ChildName
		}
		if strings.TrimSpace(in.GuardianPhone) == "" {
			in.GuardianPhone = self.GuardianPhone
		}
		if strings.TrimSpace(in.FamilyID) == "" {
			in.FamilyID = self.FamilyID
		}
	}
	phone := strings.TrimSpace(in.GuardianPhone)
	if phone != "" {
		if p, err := NormalizePhone(phone); err == nil {
			phone = p
		}
	}
	dob := normaliseDob(in.ChildDob)
	name := strings.TrimSpace(in.ChildName)
	if name == "" {
		return ScreeningResult{}, fmt.Errorf("%w: child name is required for screening", ErrInvalid)
	}
	hashes := map[string]bool{}
	for _, h := range in.DocumentHashes {
		if v := strings.ToLower(strings.TrimSpace(h)); v != "" {
			hashes[v] = true
		}
	}
	digest := screeningFingerprint(self.ID, name, dob, phone, strings.TrimSpace(in.FamilyID), strings.TrimSpace(in.Address), hashes)
	op := strings.TrimSpace(in.OperationID)
	for _, existing := range state.Screenings {
		if op != "" && existing.OperationID == op {
			if existing.InputHash != "" && existing.InputHash != digest {
				return ScreeningResult{}, ErrOperationConflict
			}
			if existing.EnquiryID != self.ID || existing.ChildName != name || existing.ChildDob != dob || existing.GuardianPhone != phone {
				return ScreeningResult{}, ErrOperationConflict
			}
			return existing, nil
		}
	}
	flags := make([]ScreeningFlag, 0)
	maxRisk := 0
	addFlag := func(f ScreeningFlag, risk int) {
		flags = append(flags, f)
		if risk > maxRisk {
			maxRisk = risk
		}
	}

	// Fuzzy duplicate / repeat applicant by name + DOB + guardian phone.
	for _, e := range enquiries {
		if e.ID == self.ID {
			continue
		}
		sim := nameSimilarity(name, e.ChildName)
		phoneMatch := phone != "" && phone == e.GuardianPhone
		if sim < 70 && !phoneMatch {
			continue
		}
		score := 0
		if sim >= 70 {
			score += sim * 40 / 100
		}
		if phoneMatch {
			score += 30
		}
		if dob != "" && dob == normaliseDob(state.ApplicantDobs[e.ID]) {
			score += 30
		}
		if score >= 60 {
			code := "repeat_applicant"
			severity := "medium"
			if e.Stage == StageLost {
				code = "prior_lost_applicant"
				severity = "low"
			}
			addFlag(ScreeningFlag{
				Code: code, Severity: severity, Score: score,
				Message:           "Possible existing applicant " + e.Reference,
				MatchedEnquiryIDs: []string{e.ID},
				Evidence:          fmt.Sprintf("name similarity %d", sim),
			}, score)
		}
	}

	// Reused documents: same document hash accepted for another enquiry.
	for _, d := range state.Documents {
		if d.EnquiryID == self.ID {
			hashes[d.FileHash] = true
		}
	}
	seenReuse := map[string]bool{}
	for _, d := range state.Documents {
		if d.EnquiryID == self.ID || !hashes[d.FileHash] {
			continue
		}
		key := d.EnquiryID + ":" + d.FileHash
		if seenReuse[key] {
			continue
		}
		seenReuse[key] = true
		addFlag(ScreeningFlag{
			Code: "reused_document", Severity: "high", Score: 80,
			Message:           "A document hash is already attached to another applicant",
			MatchedEnquiryIDs: []string{d.EnquiryID},
			Evidence:          d.Kind + " " + d.FileHash[:minInt(12, len(d.FileHash))],
		}, 80)
	}

	// Fake sibling: a claimed family whose phone or guardian does not match.
	if famID := strings.TrimSpace(in.FamilyID); famID != "" {
		if fam, err := s.Store.GetFamily(ctx, tenantID, branchID, famID); err == nil {
			if phone != "" && phone != fam.PhoneE164 {
				// A linked sibling enquiry may have a different contact phone; it is
				// only flagged when no guardian of the family has that phone either.
				known := false
				for _, g := range fam.Guardians {
					if g.PhoneE164 == phone {
						known = true
					}
				}
				if !known {
					addFlag(ScreeningFlag{
						Code: "fake_sibling", Severity: "high", Score: 75,
						Message:  "Claimed sibling family phone does not match the guardian",
						Evidence: "family " + famID,
					}, 75)
				}
			}
		}
	}

	// Verified inter-school notes for expulsion or dues.
	for _, note := range state.SchoolNotes {
		sim := nameSimilarity(name, note.ChildName)
		phoneMatch := phone != "" && note.GuardianPhone != "" && phone == note.GuardianPhone
		dobMatch := dob != "" && note.ChildDob != "" && dob == note.ChildDob
		if sim >= 80 && (phoneMatch || dobMatch || (note.GuardianPhone == "" && note.ChildDob == "")) {
			code := "prior_dues"
			if note.Kind == "expulsion" {
				code = "prior_expulsion"
			}
			addFlag(ScreeningFlag{
				Code: code, Severity: "high", Score: 90,
				Message:  "Verified inter-school note: " + note.Kind,
				Evidence: note.Detail + " (verified by " + note.VerifiedBy + ")",
			}, 90)
		}
	}

	if self.ID != "" && dob != "" {
		if state.ApplicantDobs == nil {
			state.ApplicantDobs = map[string]string{}
		}
		state.ApplicantDobs[self.ID] = dob
	}
	now := s.now()
	result := ScreeningResult{
		ID: newID(), EnquiryID: self.ID, ChildName: name, ChildDob: dob, GuardianPhone: phone,
		Flags: flags, RiskScore: maxRisk, CheckedBy: strings.TrimSpace(actorID), CheckedAt: now,
		OperationID: op, InputHash: digest,
	}
	state.Screenings = append(state.Screenings, result)
	// Screening is advisory: result is persisted even when flags are present.
	s.audit(&state, actorID, "screening.run", self.ID, fmt.Sprintf("%d flags", len(flags)))
	if _, err := s.saveRules(ctx, rs, tenantID, branchID, actorID, state.Version, state); err != nil {
		return ScreeningResult{}, err
	}
	return result, nil
}

func screeningFingerprint(enquiryID, name, dob, phone, familyID, address string, hashes map[string]bool) string {
	keys := make([]string, 0, len(hashes))
	for h := range hashes {
		keys = append(keys, h)
	}
	sort.Strings(keys)
	h := sha256.New()
	for _, part := range []string{enquiryID, name, dob, phone, familyID, address} {
		h.Write([]byte(part))
		h.Write([]byte{0})
	}
	for _, k := range keys {
		h.Write([]byte(k))
		h.Write([]byte{0})
	}
	return hex.EncodeToString(h.Sum(nil))
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// ListSchoolNotes returns verified inter-school notes for the branch.
func (s *Service) ListSchoolNotes(ctx context.Context, tenantID, branchID string) ([]SchoolNote, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	return append([]SchoolNote(nil), state.SchoolNotes...), nil
}

// ListScreenings returns recorded screening results, newest last.
func (s *Service) ListScreenings(ctx context.Context, tenantID, branchID string) ([]ScreeningResult, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	_, state, err := s.loadRules(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	return append([]ScreeningResult(nil), state.Screenings...), nil
}
