// Student bulk import (DAY-02, B-05 and Z-01).
//
// A CSV is mapped to known student columns, validated row by row, shown as a
// dry-run report, and committed in chunks. The natural key is the admission
// number inside one branch: a re-run skips rows that already exist, so it never
// creates duplicates. One bad row is returned with its row number and reason
// and never blocks the valid rows.
package imports

import (
	"context"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"sync"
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
	Inserted int
	Errors   []RowError
}

// Store persists imported students. InsertStudents must be idempotent on the
// natural key (tenant, branch, admission number).
type Store interface {
	ExistingAdmissionNumbers(ctx context.Context, tenantID, branchID string, admissionNumbers []string) (map[string]struct{}, error)
	InsertStudents(ctx context.Context, tenantID, branchID string, rows []StudentRow) (InsertResult, error)
}

// Report is the preview or commit result.
type Report struct {
	DryRun       bool       `json:"dryRun"`
	TotalRows    int        `json:"totalRows"`
	ValidRows    int        `json:"validRows"`
	NewRows      int        `json:"newRows"`
	ExistingRows int        `json:"existingRows"`
	ImportedRows int        `json:"importedRows"`
	FailedRows   int        `json:"failedRows"`
	Chunks       int        `json:"chunks"`
	Errors       []RowError `json:"errors"`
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
	return i.run(ctx, tenantID, branchID, r, mapping, false)
}

// Commit validates, then writes the valid new rows in chunks. Rows already in
// the store are counted as existing and skipped.
func (i *Importer) Commit(
	ctx context.Context, tenantID, branchID string, r io.Reader, mapping map[string]string,
) (Report, error) {
	return i.run(ctx, tenantID, branchID, r, mapping, true)
}

func (i *Importer) run(
	ctx context.Context, tenantID, branchID string, r io.Reader, mapping map[string]string, commit bool,
) (Report, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return Report{}, ErrScope
	}
	if i == nil || i.Store == nil {
		return Report{}, ErrStore
	}
	rows, failures, total, err := parseStudents(r, mapping)
	if err != nil {
		return Report{}, err
	}
	if failures == nil {
		failures = []RowError{}
	}
	report := Report{
		DryRun:     !commit,
		TotalRows:  total,
		ValidRows:  total - len(failures),
		FailedRows: len(failures),
		Errors:     failures,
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
		if len(result.Errors) > 0 {
			report.Errors = append(report.Errors, result.Errors...)
		}
		report.ExistingRows += len(fresh) - result.Inserted - len(result.Errors)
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

// DefaultMapping maps headers that look like the template columns. A caller can
// override it with an explicit map of source header to target field.
func DefaultMapping(headers []string) map[string]string {
	out := make(map[string]string)
	for _, h := range headers {
		h = strings.TrimSpace(strings.TrimPrefix(h, "\ufeff"))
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
}

func fieldForHeader(h string) string {
	normal := normalizeHeader(h)
	switch normal {
	case FieldAdmissionNumber, FieldLegalName, FieldCallName, FieldUrduName,
		FieldAcademicYear, FieldClassLabel, FieldSectionLabel, FieldRollNumber:
		return normal
	}
	return headerAliases[normal]
}

func normalizeHeader(h string) string {
	h = strings.ToLower(strings.TrimSpace(strings.TrimPrefix(h, "\ufeff")))
	var b strings.Builder
	lastUnderscore := false
	for _, r := range h {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			lastUnderscore = false
		} else if !lastUnderscore {
			b.WriteByte('_')
			lastUnderscore = true
		}
	}
	return strings.Trim(b.String(), "_")
}

func parseStudents(r io.Reader, mapping map[string]string) ([]StudentRow, []RowError, int, error) {
	if r == nil {
		return nil, nil, 0, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	reader := csv.NewReader(r)
	reader.FieldsPerRecord = -1
	header, err := reader.Read()
	if errors.Is(err, io.EOF) {
		return nil, nil, 0, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	if err != nil {
		return nil, nil, 0, fmt.Errorf("%w: %v", ErrFile, err)
	}
	if len(header) > 0 {
		header[0] = strings.TrimPrefix(header[0], "\ufeff")
	}
	columns, err := resolveMapping(header, mapping)
	if err != nil {
		return nil, nil, 0, err
	}

	rows := make([]StudentRow, 0)
	failures := make([]RowError, 0)
	seenAdmission := make(map[string]int)
	seenRoll := make(map[string]int)
	total := 0
	rowNumber := 1
	for {
		record, err := reader.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		rowNumber++
		if err != nil {
			return nil, nil, total, fmt.Errorf("%w: row %d: %v", ErrFile, rowNumber, err)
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
			return strings.TrimSpace(record[idx])
		}
		row := StudentRow{
			Row:             rowNumber,
			AdmissionNumber: cell(FieldAdmissionNumber),
			LegalName:       cell(FieldLegalName),
			CallName:        cell(FieldCallName),
			UrduName:        cell(FieldUrduName),
			AcademicYear:    cell(FieldAcademicYear),
			ClassLabel:      cell(FieldClassLabel),
			SectionLabel:    cell(FieldSectionLabel),
			RollNumber:      cell(FieldRollNumber),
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
	return rows, failures, total, nil
}

func resolveMapping(header []string, mapping map[string]string) (map[string]int, error) {
	if len(mapping) == 0 {
		mapping = DefaultMapping(header)
	}
	indexBySource := make(map[string]int, len(header))
	for i, h := range header {
		indexBySource[strings.TrimSpace(strings.TrimPrefix(h, "\ufeff"))] = i
	}
	columns := make(map[string]int)
	sourceFor := make(map[string]string)
	for source, target := range mapping {
		source = strings.TrimSpace(strings.TrimPrefix(source, "\ufeff"))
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

func isKnownField(target string) bool {
	switch target {
	case FieldAdmissionNumber, FieldLegalName, FieldCallName, FieldUrduName,
		FieldAcademicYear, FieldClassLabel, FieldSectionLabel, FieldRollNumber:
		return true
	}
	return false
}

func allEmpty(record []string) bool {
	for _, cell := range record {
		if strings.TrimSpace(cell) != "" {
			return false
		}
	}
	return true
}

func validateRow(row StudentRow) string {
	if row.AdmissionNumber == "" {
		return "admission number is required"
	}
	if len(row.AdmissionNumber) > 40 {
		return "admission number must be 40 characters or fewer"
	}
	if row.LegalName == "" {
		return "legal name is required"
	}
	if len(row.LegalName) > 200 || len(row.CallName) > 200 || len(row.UrduName) > 200 {
		return "names must be 200 characters or fewer"
	}
	if len(row.AcademicYear) > 32 {
		return "academic year must be 32 characters or fewer"
	}
	if row.ClassLabel == "" && row.SectionLabel == "" && row.RollNumber == "" {
		return ""
	}
	if row.ClassLabel == "" || row.SectionLabel == "" || row.RollNumber == "" {
		return "class, section and roll number are all required"
	}
	if len(row.ClassLabel) > 32 || len(row.SectionLabel) > 32 {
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

// MemoryStore is an idempotent in-memory store for tests and previews.
type MemoryStore struct {
	mu   sync.Mutex
	rows map[string]map[string]StudentRow
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{rows: make(map[string]map[string]StudentRow)}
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
	}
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
