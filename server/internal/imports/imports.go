// Student bulk import (DAY-02, B-05 and Z-01).
//
// A CSV is mapped to known student columns, validated row by row, shown as a
// dry-run report, and committed in chunks. The natural key is the admission
// number inside one branch: a re-run skips rows that already exist, so it never
// creates duplicates. One bad row is returned with its row number and reason
// and never blocks the valid rows.
package imports

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/csv"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"unicode"
	"unicode/utf8"
)

const (
	FieldAdmissionNumber = "admission_number"
	FieldLegalName       = "legal_name"
	FieldCallName        = "call_name"
	FieldUrduName        = "urdu_name"
	FieldAcademicYear    = "academic_year"
	FieldClassLabel      = "class_label"
	FieldSectionLabel    = "section_label"
	FieldRollNumber      = "roll_number"
)

// TemplateCSV is the header row the wizard offers for download or paste.
const TemplateCSV = "admission_number,legal_name,call_name,urdu_name,academic_year,class_label,section_label,roll_number\n"

var (
	// ErrScope means the tenant or branch is missing.
	ErrScope = errors.New("imports: tenant and branch are required")
	// ErrStore means no import store is configured.
	ErrStore = errors.New("imports: store is not configured")
	// ErrFile means the CSV could not be read.
	ErrFile = errors.New("imports: invalid CSV")
	// ErrMapping means a mapped column or required field is missing or repeated.
	ErrMapping = errors.New("imports: invalid column mapping")
	// ErrUndo means the undo request has no valid bundle id.
	ErrUndo = errors.New("imports: invalid undo request")
	// ErrNotFound means the undo bundle does not exist in this branch.
	ErrNotFound = errors.New("imports: undo bundle not found")
)

var rollNumberPattern = regexp.MustCompile(`^[0-9]{1,6}$`)

// StudentRow is one validated CSV row. Row is the 1-based file row, so the
// header is row 1 and the first learner is row 2.
type StudentRow struct {
	Row             int    `json:"row"`
	AdmissionNumber string `json:"admissionNumber"`
	LegalName       string `json:"legalName"`
	CallName        string `json:"callName,omitempty"`
	UrduName        string `json:"urduName,omitempty"`
	AcademicYear    string `json:"academicYear,omitempty"`
	ClassLabel      string `json:"classLabel,omitempty"`
	SectionLabel    string `json:"sectionLabel,omitempty"`
	RollNumber      string `json:"rollNumber,omitempty"`
}

// RowError is one refused row with a human-readable reason.
type RowError struct {
	Row             int    `json:"row"`
	AdmissionNumber string `json:"admissionNumber,omitempty"`
	Reason          string `json:"reason"`
}

// InsertResult reports how many rows a store wrote and any rows the database
// refused individually (for example a roll number already used in the class).
type InsertResult struct {
	Inserted           int
	InsertedAdmissions []string
	Errors             []RowError
}

// UndoResult reports what an undo bundle removed.
type UndoResult struct {
	BundleID      string `json:"bundleId"`
	RemovedRows   int    `json:"removedRows"`
	AlreadyUndone bool   `json:"alreadyUndone"`
}

// Store persists imported students. InsertStudents must be idempotent on the
// natural key (tenant, branch, admission number). SaveUndoBundle records the
// admissions written by one commit so UndoBundle can remove them once.
type Store interface {
	ExistingAdmissionNumbers(ctx context.Context, tenantID, branchID string, admissionNumbers []string) (map[string]struct{}, error)
	InsertStudents(ctx context.Context, tenantID, branchID string, rows []StudentRow) (InsertResult, error)
	SaveUndoBundle(ctx context.Context, tenantID, branchID, bundleID, actorID string, admissions []string) error
	UndoBundle(ctx context.Context, tenantID, branchID, bundleID, actorID string) (UndoResult, error)
}

// Report is the preview or commit result.
type Report struct {
	DryRun       bool              `json:"dryRun"`
	TotalRows    int               `json:"totalRows"`
	ValidRows    int               `json:"validRows"`
	NewRows      int               `json:"newRows"`
	ExistingRows int               `json:"existingRows"`
	ImportedRows int               `json:"importedRows"`
	FailedRows   int               `json:"failedRows"`
	Chunks       int               `json:"chunks"`
	Errors       []RowError        `json:"errors"`
	Suggestions  map[string]string `json:"suggestions,omitempty"`
	UndoBundleID string            `json:"undoBundleId,omitempty"`
}

// ErrorCSV returns the row failures as a CSV with row, admission number and
// reason, ready to download as the row-level error file.
func (r Report) ErrorCSV() string {
	var b strings.Builder
	w := csv.NewWriter(&b)
	_ = w.Write([]string{"row", "admission_number", "reason"})
	for _, e := range r.Errors {
		_ = w.Write([]string{strconv.Itoa(e.Row), e.AdmissionNumber, e.Reason})
	}
	w.Flush()
	return b.String()
}

// Importer validates, previews and commits a CSV into a Store.
type Importer struct {
	Store     Store
	ChunkSize int
}

func (i *Importer) chunkSize() int {
	if i == nil || i.ChunkSize <= 0 {
		return 500
	}
	if i.ChunkSize > 1000 {
		return 1000
	}
	return i.ChunkSize
}

// Preview is a dry run: it validates and counts new rows without writing.
func (i *Importer) Preview(
	ctx context.Context, tenantID, branchID string, r io.Reader, mapping map[string]string,
) (Report, error) {
	return i.run(ctx, tenantID, branchID, "", r, mapping, false)
}

// Commit validates, then writes the valid new rows in chunks. Rows already in
// the store are counted as existing and skipped. The undo bundle records the
// actor as empty when the caller does not name one.
func (i *Importer) Commit(
	ctx context.Context, tenantID, branchID string, r io.Reader, mapping map[string]string,
) (Report, error) {
	return i.run(ctx, tenantID, branchID, "", r, mapping, true)
}

// CommitAs is Commit with the actor recorded on the undo bundle.
func (i *Importer) CommitAs(
	ctx context.Context, tenantID, branchID, actorID string, r io.Reader, mapping map[string]string,
) (Report, error) {
	return i.run(ctx, tenantID, branchID, strings.TrimSpace(actorID), r, mapping, true)
}

// Undo removes the students written by one commit bundle. A second undo of the
// same bundle reports AlreadyUndone and removes nothing.
func (i *Importer) Undo(ctx context.Context, tenantID, branchID, actorID, bundleID string) (UndoResult, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return UndoResult{}, ErrScope
	}
	if i == nil || i.Store == nil {
		return UndoResult{}, ErrStore
	}
	id := strings.TrimSpace(bundleID)
	if !uuidPattern.MatchString(id) {
		return UndoResult{}, fmt.Errorf("%w: bundleId must be a UUID", ErrUndo)
	}
	return i.Store.UndoBundle(ctx, tenant, branch, id, strings.TrimSpace(actorID))
}

func (i *Importer) run(
	ctx context.Context, tenantID, branchID, actorID string, r io.Reader, mapping map[string]string, commit bool,
) (Report, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return Report{}, ErrScope
	}
	if i == nil || i.Store == nil {
		return Report{}, ErrStore
	}
	rows, failures, total, suggestions, err := parseStudents(r, mapping)
	if err != nil {
		return Report{}, err
	}
	if failures == nil {
		failures = []RowError{}
	}
	report := Report{
		DryRun:      !commit,
		TotalRows:   total,
		ValidRows:   total - len(failures),
		FailedRows:  len(failures),
		Errors:      failures,
		Suggestions: suggestions,
	}
	if len(rows) == 0 {
		return report, nil
	}

	if !commit {
		keys := admissionKeys(rows)
		existing, err := i.Store.ExistingAdmissionNumbers(ctx, tenant, branch, keys)
		if err != nil {
			return report, err
		}
		for _, row := range rows {
			if _, ok := existing[row.AdmissionNumber]; ok {
				report.ExistingRows++
			} else {
				report.NewRows++
			}
		}
		return report, nil
	}

	size := i.chunkSize()
	insertedAdmissions := make([]string, 0, len(rows))
	for start := 0; start < len(rows); start += size {
		end := start + size
		if end > len(rows) {
			end = len(rows)
		}
		chunk := rows[start:end]
		existing, err := i.Store.ExistingAdmissionNumbers(ctx, tenant, branch, admissionKeys(chunk))
		if err != nil {
			return report, err
		}
		fresh := make([]StudentRow, 0, len(chunk))
		for _, row := range chunk {
			if _, ok := existing[row.AdmissionNumber]; ok {
				report.ExistingRows++
				continue
			}
			report.NewRows++
			fresh = append(fresh, row)
		}
		if len(fresh) == 0 {
			continue
		}
		report.Chunks++
		result, err := i.Store.InsertStudents(ctx, tenant, branch, fresh)
		if err != nil {
			return report, err
		}
		report.ImportedRows += result.Inserted
		insertedAdmissions = append(insertedAdmissions, result.InsertedAdmissions...)
		if len(result.Errors) > 0 {
			report.Errors = append(report.Errors, result.Errors...)
		}
		report.ExistingRows += len(fresh) - result.Inserted - len(result.Errors)
	}
	if len(insertedAdmissions) > 0 {
		bundleID := newID()
		if err := i.Store.SaveUndoBundle(ctx, tenant, branch, bundleID, actorID, insertedAdmissions); err != nil {
			return report, err
		}
		report.UndoBundleID = bundleID
	}
	report.FailedRows = len(report.Errors)
	report.ValidRows = total - report.FailedRows
	if report.ValidRows < 0 {
		report.ValidRows = 0
	}
	return report, nil
}

func admissionKeys(rows []StudentRow) []string {
	keys := make([]string, 0, len(rows))
	for _, row := range rows {
		keys = append(keys, row.AdmissionNumber)
	}
	return keys
}

// bidiTrim removes direction marks and byte-order marks around cell text so a
// pasted Urdu/English spreadsheet header or name matches cleanly.
const bidiTrim = "\ufeff\u200e\u200f\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069"

func cleanText(value string) string {
	return strings.Trim(value, " \t\r\n"+bidiTrim)
}

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

// DefaultMapping maps headers that look like the template columns, including
// common English/Urdu aliases. A caller can override it with an explicit map of
// source header to target field.
func DefaultMapping(headers []string) map[string]string {
	out := make(map[string]string)
	for _, raw := range headers {
		h := cleanText(strings.TrimPrefix(raw, "\ufeff"))
		if h == "" {
			continue
		}
		if target := fieldForHeader(h); target != "" {
			out[h] = target
		}
	}
	return out
}

var headerAliases = map[string]string{
	"admission_no": FieldAdmissionNumber, "admission": FieldAdmissionNumber,
	"admissionnumber": FieldAdmissionNumber,
	"legalname":       FieldLegalName, "legal": FieldLegalName, "student_name": FieldLegalName,
	"callname": FieldCallName, "preferred": FieldCallName, "preferred_name": FieldCallName, "preferredname": FieldCallName,
	"urduname": FieldUrduName, "urdu": FieldUrduName,
	"year": FieldAcademicYear, "academicyear": FieldAcademicYear,
	"class": FieldClassLabel, "grade": FieldClassLabel, "classlabel": FieldClassLabel, "grade_label": FieldClassLabel,
	"section": FieldSectionLabel, "sectionlabel": FieldSectionLabel,
	"roll": FieldRollNumber, "roll_no": FieldRollNumber, "rollno": FieldRollNumber, "rollnumber": FieldRollNumber,
	// Urdu headers, normalized so spaces become underscores.
	"داخلہ_نمبر": FieldAdmissionNumber, "داخلہ": FieldAdmissionNumber,
	"نام": FieldLegalName, "طالب_علم_کا_نام": FieldLegalName, "طالب_علم": FieldLegalName, "نام_طالب_علم": FieldLegalName,
	"کال_نام": FieldCallName, "پکارنے_کا_نام": FieldCallName, "مختصر_نام": FieldCallName, "عرفیت": FieldCallName,
	"اردو_نام":   FieldUrduName,
	"تعلیمی_سال": FieldAcademicYear, "سال": FieldAcademicYear,
	"کلاس": FieldClassLabel, "جماعت": FieldClassLabel, "درجہ": FieldClassLabel,
	"سیکشن": FieldSectionLabel, "شعبہ": FieldSectionLabel,
	"رول_نمبر": FieldRollNumber, "رول": FieldRollNumber,
}

var knownFields = map[string]bool{
	FieldAdmissionNumber: true, FieldLegalName: true, FieldCallName: true, FieldUrduName: true,
	FieldAcademicYear: true, FieldClassLabel: true, FieldSectionLabel: true, FieldRollNumber: true,
}

func fieldForHeader(h string) string {
	normal := normalizeHeader(h)
	if knownFields[normal] {
		return normal
	}
	return headerAliases[normal]
}

func normalizeHeader(h string) string {
	h = strings.ToLower(cleanText(strings.TrimPrefix(h, "\ufeff")))
	var b strings.Builder
	lastUnderscore := false
	for _, r := range h {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
			lastUnderscore = false
		} else if !lastUnderscore {
			b.WriteByte('_')
			lastUnderscore = true
		}
	}
	return strings.Trim(b.String(), "_")
}

func detectDelimiter(data []byte) rune {
	first := data
	if i := bytes.IndexByte(data, '\n'); i >= 0 {
		first = data[:i]
	}
	if bytes.Count(first, []byte("\t")) > bytes.Count(first, []byte(",")) {
		return '\t'
	}
	return ','
}

func parseStudents(r io.Reader, mapping map[string]string) ([]StudentRow, []RowError, int, map[string]string, error) {
	if r == nil {
		return nil, nil, 0, nil, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, nil, 0, nil, fmt.Errorf("%w: %v", ErrFile, err)
	}
	reader := csv.NewReader(bytes.NewReader(data))
	reader.Comma = detectDelimiter(data)
	reader.FieldsPerRecord = -1
	header, err := reader.Read()
	if errors.Is(err, io.EOF) {
		return nil, nil, 0, nil, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	if err != nil {
		return nil, nil, 0, nil, fmt.Errorf("%w: %v", ErrFile, err)
	}
	for i := range header {
		header[i] = cleanText(strings.TrimPrefix(header[i], "\ufeff"))
	}
	suggestions := DefaultMapping(header)
	columns, err := resolveMapping(header, mapping)
	if err != nil {
		return nil, nil, 0, nil, err
	}

	rows := make([]StudentRow, 0)
	failures := make([]RowError, 0)
	seenAdmission := make(map[string]int)
	seenRoll := make(map[string]int)
	carry := make(map[string]string)
	total := 0
	rowNumber := 1
	for {
		record, err := reader.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		rowNumber++
		if err != nil {
			return nil, nil, total, nil, fmt.Errorf("%w: row %d: %v", ErrFile, rowNumber, err)
		}
		if allEmpty(record) {
			continue
		}
		total++
		cell := func(field string) string {
			idx, ok := columns[field]
			if !ok || idx >= len(record) {
				return ""
			}
			return cleanText(record[idx])
		}
		// A legacy spreadsheet with vertically merged cells repeats the value
		// only on the first row of each group. Carry the last value down for
		// the grouping columns when the row belongs to a class group, never for
		// admission, name or roll number. A row with no class, section or roll
		// stays unplaced instead of inheriting an earlier group.
		rawYear := cell(FieldAcademicYear)
		rawClass := cell(FieldClassLabel)
		rawSection := cell(FieldSectionLabel)
		rawRoll := cell(FieldRollNumber)
		academicYear, classLabel, sectionLabel := rawYear, rawClass, rawSection
		if rawClass != "" || rawSection != "" || rawRoll != "" {
			group := func(field, value string) string {
				if value != "" {
					carry[field] = value
					return value
				}
				return carry[field]
			}
			academicYear = group(FieldAcademicYear, rawYear)
			classLabel = group(FieldClassLabel, rawClass)
			sectionLabel = group(FieldSectionLabel, rawSection)
		} else if rawYear != "" {
			carry[FieldAcademicYear] = rawYear
		}
		row := StudentRow{
			Row:             rowNumber,
			AdmissionNumber: cell(FieldAdmissionNumber),
			LegalName:       cell(FieldLegalName),
			CallName:        cell(FieldCallName),
			UrduName:        cell(FieldUrduName),
			AcademicYear:    academicYear,
			ClassLabel:      classLabel,
			SectionLabel:    sectionLabel,
			RollNumber:      rawRoll,
		}
		reason := validateRow(row)
		if reason == "" && row.AdmissionNumber != "" {
			if first, dup := seenAdmission[row.AdmissionNumber]; dup {
				reason = fmt.Sprintf("duplicate admission number %s in this file (first at row %d)", row.AdmissionNumber, first)
			}
		}
		if reason == "" && row.RollNumber != "" {
			key := rollKey(row)
			if first, dup := seenRoll[key]; dup {
				reason = fmt.Sprintf("roll number %s is duplicated in this class and section (first at row %d)", row.RollNumber, first)
			}
		}
		if reason != "" {
			failures = append(failures, RowError{
				Row: row.Row, AdmissionNumber: row.AdmissionNumber, Reason: reason,
			})
			continue
		}
		seenAdmission[row.AdmissionNumber] = row.Row
		if row.RollNumber != "" {
			seenRoll[rollKey(row)] = row.Row
		}
		rows = append(rows, row)
	}
	return rows, failures, total, suggestions, nil
}

func resolveMapping(header []string, mapping map[string]string) (map[string]int, error) {
	if len(mapping) == 0 {
		mapping = DefaultMapping(header)
	}
	indexBySource := make(map[string]int, len(header))
	for i, h := range header {
		indexBySource[cleanText(strings.TrimPrefix(h, "\ufeff"))] = i
	}
	columns := make(map[string]int)
	sourceFor := make(map[string]string)
	for source, target := range mapping {
		source = cleanText(strings.TrimPrefix(source, "\ufeff"))
		target = strings.TrimSpace(target)
		if source == "" || target == "" || target == "ignore" {
			continue
		}
		if !isKnownField(target) {
			return nil, fmt.Errorf("%w: unknown field %q", ErrMapping, target)
		}
		idx, ok := indexBySource[source]
		if !ok {
			return nil, fmt.Errorf("%w: column %q is not in the file", ErrMapping, source)
		}
		if prev, dup := sourceFor[target]; dup {
			return nil, fmt.Errorf("%w: field %q is mapped from both %q and %q", ErrMapping, target, prev, source)
		}
		sourceFor[target] = source
		columns[target] = idx
	}
	for _, required := range []string{FieldAdmissionNumber, FieldLegalName} {
		if _, ok := columns[required]; !ok {
			return nil, fmt.Errorf("%w: %s is required", ErrMapping, required)
		}
	}
	return columns, nil
}

func isKnownField(target string) bool { return knownFields[target] }

func allEmpty(record []string) bool {
	for _, cell := range record {
		if cleanText(cell) != "" {
			return false
		}
	}
	return true
}

func validateRow(row StudentRow) string {
	if row.AdmissionNumber == "" {
		return "admission number is required"
	}
	if utf8.RuneCountInString(row.AdmissionNumber) > 40 {
		return "admission number must be 40 characters or fewer"
	}
	if row.LegalName == "" {
		return "legal name is required"
	}
	if utf8.RuneCountInString(row.LegalName) > 200 || utf8.RuneCountInString(row.CallName) > 200 || utf8.RuneCountInString(row.UrduName) > 200 {
		return "names must be 200 characters or fewer"
	}
	if utf8.RuneCountInString(row.AcademicYear) > 32 {
		return "academic year must be 32 characters or fewer"
	}
	if row.ClassLabel == "" && row.SectionLabel == "" && row.RollNumber == "" {
		return ""
	}
	if row.ClassLabel == "" || row.SectionLabel == "" || row.RollNumber == "" {
		return "class, section and roll number are all required"
	}
	if utf8.RuneCountInString(row.ClassLabel) > 32 || utf8.RuneCountInString(row.SectionLabel) > 32 {
		return "class and section must be 32 characters or fewer"
	}
	if !rollNumberPattern.MatchString(row.RollNumber) {
		return "roll number must be 1 to 6 digits"
	}
	return ""
}

func rollKey(row StudentRow) string {
	return row.AcademicYear + "|" + row.ClassLabel + "|" + row.SectionLabel + "|" + row.RollNumber
}

type memoryUndoBundle struct {
	admissions []string
	undone     bool
}

// MemoryStore is an idempotent in-memory store for tests and previews.
type MemoryStore struct {
	mu      sync.Mutex
	rows    map[string]map[string]StudentRow
	bundles map[string]map[string]*memoryUndoBundle
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		rows:    make(map[string]map[string]StudentRow),
		bundles: make(map[string]map[string]*memoryUndoBundle),
	}
}

func storeKey(tenantID, branchID string) string {
	return strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID)
}

// ExistingAdmissionNumbers returns the keys already saved in this branch.
func (m *MemoryStore) ExistingAdmissionNumbers(
	_ context.Context, tenantID, branchID string, keys []string,
) (map[string]struct{}, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	found := make(map[string]struct{})
	bucket := m.rows[storeKey(tenantID, branchID)]
	for _, key := range keys {
		if _, ok := bucket[key]; ok {
			found[key] = struct{}{}
		}
	}
	return found, nil
}

// InsertStudents saves only admissions that are not already present.
func (m *MemoryStore) InsertStudents(
	_ context.Context, tenantID, branchID string, rows []StudentRow,
) (InsertResult, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := storeKey(tenantID, branchID)
	bucket := m.rows[key]
	if bucket == nil {
		bucket = make(map[string]StudentRow)
		m.rows[key] = bucket
	}
	result := InsertResult{Errors: []RowError{}}
	for _, row := range rows {
		if _, exists := bucket[row.AdmissionNumber]; exists {
			continue
		}
		bucket[row.AdmissionNumber] = row
		result.Inserted++
		result.InsertedAdmissions = append(result.InsertedAdmissions, row.AdmissionNumber)
	}
	return result, nil
}

// SaveUndoBundle records which admissions one commit wrote.
func (m *MemoryStore) SaveUndoBundle(
	_ context.Context, tenantID, branchID, bundleID, _ string, admissions []string,
) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := storeKey(tenantID, branchID)
	if m.bundles[key] == nil {
		m.bundles[key] = make(map[string]*memoryUndoBundle)
	}
	m.bundles[key][bundleID] = &memoryUndoBundle{
		admissions: append([]string(nil), admissions...),
	}
	return nil
}

// UndoBundle removes the students of one bundle once.
func (m *MemoryStore) UndoBundle(
	_ context.Context, tenantID, branchID, bundleID, _ string,
) (UndoResult, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := storeKey(tenantID, branchID)
	bundle := m.bundles[key][bundleID]
	if bundle == nil {
		return UndoResult{}, ErrNotFound
	}
	result := UndoResult{BundleID: bundleID}
	if bundle.undone {
		result.AlreadyUndone = true
		return result, nil
	}
	bucket := m.rows[key]
	for _, admission := range bundle.admissions {
		if _, ok := bucket[admission]; ok {
			delete(bucket, admission)
			result.RemovedRows++
		}
	}
	bundle.undone = true
	return result, nil
}

// Count returns the number of students stored for one branch.
func (m *MemoryStore) Count(tenantID, branchID string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.rows[storeKey(tenantID, branchID)])
}

// Get returns one stored row by admission number.
func (m *MemoryStore) Get(tenantID, branchID, admissionNumber string) (StudentRow, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	row, ok := m.rows[storeKey(tenantID, branchID)][strings.TrimSpace(admissionNumber)]
	return row, ok
}
