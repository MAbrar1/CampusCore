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
	"time"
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

// UndoWindow is how long a committed import can be undone (B-05).
const UndoWindow = 24 * time.Hour

var (
	// ErrScope means the tenant or branch is missing.
	ErrScope = errors.New("imports: tenant and branch are required")
	// ErrStore means no import store is configured.
	ErrStore = errors.New("imports: store is not configured")
	// ErrFile means the CSV could not be read.
	ErrFile = errors.New("imports: invalid CSV")
	// ErrMapping means a mapped column or required field is missing or repeated.
	ErrMapping = errors.New("imports: invalid column mapping")
	// ErrInvalid means a request field is missing or malformed.
	ErrInvalid = errors.New("imports: invalid request")
	// ErrBundle means the undo bundle does not exist in this branch.
	ErrBundle = errors.New("imports: undo bundle not found")
	// ErrUndoConflict means the undo bundle was already undone.
	ErrUndoConflict = errors.New("imports: undo bundle is no longer active")
	// ErrUndoExpired means the 24-hour undo window for the bundle has passed.
	ErrUndoExpired = errors.New("imports: undo window has expired")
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
	Inserted    int
	InsertedIDs []string
	Errors      []RowError
}

// UndoBundle records the students created by one commit so the import can be
// undone as one reversible bundle. A bundle is active until it is undone.
type UndoBundle struct {
	ID           string `json:"id"`
	Status       string `json:"status"`
	ImportedRows int    `json:"importedRows"`
	RemovedRows  int    `json:"removedRows,omitempty"`
	CreatedBy    string `json:"createdBy,omitempty"`
	CreatedAt    string `json:"createdAt,omitempty"`
	UndoneBy     string `json:"undoneBy,omitempty"`
	UndoneAt     string `json:"undoneAt,omitempty"`
}

// Store persists imported students. InsertStudents must be idempotent on the
// natural key (tenant, branch, admission number).
type Store interface {
	ExistingAdmissionNumbers(ctx context.Context, tenantID, branchID string, admissionNumbers []string) (map[string]struct{}, error)
	InsertStudents(ctx context.Context, tenantID, branchID string, rows []StudentRow) (InsertResult, error)
	CreateUndoBundle(ctx context.Context, tenantID, branchID, actorID string, studentIDs []string) (UndoBundle, error)
	UndoImport(ctx context.Context, tenantID, branchID, actorID, bundleID string, now time.Time) (UndoBundle, error)
}

// Report is the preview or commit result.
type Report struct {
	DryRun       bool        `json:"dryRun"`
	TotalRows    int         `json:"totalRows"`
	ValidRows    int         `json:"validRows"`
	NewRows      int         `json:"newRows"`
	ExistingRows int         `json:"existingRows"`
	ImportedRows int         `json:"importedRows"`
	FailedRows   int         `json:"failedRows"`
	Chunks       int         `json:"chunks"`
	Errors       []RowError  `json:"errors"`
	UndoBundle   *UndoBundle `json:"undoBundle,omitempty"`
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
	// Now is an optional clock for tests; nil uses the current UTC time.
	Now func() time.Time
}

func (i *Importer) now() time.Time {
	if i != nil && i.Now != nil {
		return i.Now().UTC()
	}
	return time.Now().UTC()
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
	table, err := parseCSV(r)
	if err != nil {
		return Report{}, err
	}
	return i.PreviewTable(ctx, tenantID, branchID, table, mapping)
}

// Commit validates, then writes the valid new rows in chunks. Rows already in
// the store are counted as existing and skipped.
func (i *Importer) Commit(
	ctx context.Context, tenantID, branchID string, r io.Reader, mapping map[string]string,
) (Report, error) {
	table, err := parseCSV(r)
	if err != nil {
		return Report{}, err
	}
	return i.CommitTable(ctx, tenantID, branchID, "import", table, mapping)
}

// PreviewTable is Preview over an already parsed CSV or spreadsheet table.
func (i *Importer) PreviewTable(
	ctx context.Context, tenantID, branchID string, table sheet, mapping map[string]string,
) (Report, error) {
	return i.runTable(ctx, tenantID, branchID, "", table, mapping, false)
}

// CommitTable is Commit over an already parsed CSV or spreadsheet table. actor
// is stored on the undo bundle created for the rows written by this commit.
func (i *Importer) CommitTable(
	ctx context.Context, tenantID, branchID, actor string, table sheet, mapping map[string]string,
) (Report, error) {
	return i.runTable(ctx, tenantID, branchID, actor, table, mapping, true)
}

// Undo removes the students created by one commit bundle. A bundle can be
// undone once within UndoWindow (24 hours); a later or second attempt is refused.
func (i *Importer) Undo(
	ctx context.Context, tenantID, branchID, actorID, bundleID string,
) (UndoBundle, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return UndoBundle{}, ErrScope
	}
	if i == nil || i.Store == nil {
		return UndoBundle{}, ErrStore
	}
	id := strings.TrimSpace(bundleID)
	if !uuidPattern.MatchString(id) {
		return UndoBundle{}, fmt.Errorf("%w: bundleId must be a UUID", ErrInvalid)
	}
	actor := strings.TrimSpace(actorID)
	if actor == "" {
		return UndoBundle{}, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return i.Store.UndoImport(ctx, tenant, branch, actor, id, i.now())
}

func (i *Importer) runTable(
	ctx context.Context, tenantID, branchID, actor string, table sheet, mapping map[string]string, commit bool,
) (Report, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return Report{}, ErrScope
	}
	if i == nil || i.Store == nil {
		return Report{}, ErrStore
	}
	rows, failures, total, err := parseStudentsFrom(table, mapping)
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

	insertedIDs := []string{}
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
		insertedIDs = append(insertedIDs, result.InsertedIDs...)
		if len(result.Errors) > 0 {
			report.Errors = append(report.Errors, result.Errors...)
		}
		report.ExistingRows += len(fresh) - result.Inserted - len(result.Errors)
	}
	if len(insertedIDs) > 0 {
		if strings.TrimSpace(actor) == "" {
			actor = "import"
		}
		bundle, err := i.Store.CreateUndoBundle(ctx, tenant, branch, actor, insertedIDs)
		if err != nil {
			return report, err
		}
		report.UndoBundle = &bundle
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

// DefaultMapping maps headers that look like the template columns in English
// or Urdu. A caller can override it with an explicit source-to-target map.
func DefaultMapping(headers []string) map[string]string {
	out := make(map[string]string)
	for _, item := range SuggestMapping(headers) {
		out[item.Source] = item.Target
	}
	return out
}

func parseCSV(r io.Reader) (sheet, error) {
	if r == nil {
		return sheet{}, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	reader := csv.NewReader(r)
	reader.FieldsPerRecord = -1
	header, err := reader.Read()
	if errors.Is(err, io.EOF) {
		return sheet{}, fmt.Errorf("%w: the file is empty", ErrFile)
	}
	if err != nil {
		return sheet{}, fmt.Errorf("%w: %v", ErrFile, err)
	}
	rows := make([]sourceRow, 0)
	rowNumber := 1
	for {
		record, err := reader.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		rowNumber++
		if err != nil {
			return sheet{}, fmt.Errorf("%w: row %d: %v", ErrFile, rowNumber, err)
		}
		if allEmpty(record) {
			continue
		}
		rows = append(rows, sourceRow{number: rowNumber, cells: record})
	}
	return sheet{header: uniqueHeaders(header), rows: rows}, nil
}

func parseStudentsFrom(table sheet, mapping map[string]string) ([]StudentRow, []RowError, int, error) {
	columns, err := resolveMapping(table.header, mapping)
	if err != nil {
		return nil, nil, 0, err
	}
	rows := make([]StudentRow, 0)
	failures := make([]RowError, 0)
	seenAdmission := make(map[string]int)
	seenRoll := make(map[string]int)
	total := 0
	for _, record := range table.rows {
		if allEmpty(record.cells) {
			continue
		}
		total++
		cell := func(field string) string {
			idx, ok := columns[field]
			if !ok || idx >= len(record.cells) {
				return ""
			}
			return strings.TrimSpace(record.cells[idx])
		}
		row := StudentRow{
			Row:             record.number,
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
		key := strings.TrimSpace(strings.TrimPrefix(h, "\ufeff"))
		if key != "" {
			indexBySource[key] = i
		}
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
	mu        sync.Mutex
	rows      map[string]map[string]StudentRow
	ids       map[string]map[string]string
	bundles   map[string]*memoryBundle
	seq       uint64
	bundleSeq uint64
}

type memoryBundle struct {
	tenant     string
	branch     string
	info       UndoBundle
	studentIDs []string
}

func memoryUUID(n uint64) string {
	return fmt.Sprintf("%08x-0000-4000-8000-%012x", n&0xffffffff, n)
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		rows:    make(map[string]map[string]StudentRow),
		ids:     make(map[string]map[string]string),
		bundles: make(map[string]*memoryBundle),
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
	idBucket := m.ids[key]
	if idBucket == nil {
		idBucket = make(map[string]string)
		m.ids[key] = idBucket
	}
	result := InsertResult{Errors: []RowError{}}
	for _, row := range rows {
		if _, exists := bucket[row.AdmissionNumber]; exists {
			continue
		}
		m.seq++
		studentID := memoryUUID(m.seq)
		bucket[row.AdmissionNumber] = row
		idBucket[row.AdmissionNumber] = studentID
		result.Inserted++
		result.InsertedIDs = append(result.InsertedIDs, studentID)
	}
	return result, nil
}

// CreateUndoBundle records the student ids written by one commit.
func (m *MemoryStore) CreateUndoBundle(
	_ context.Context, tenantID, branchID, actorID string, studentIDs []string,
) (UndoBundle, error) {
	if len(studentIDs) == 0 {
		return UndoBundle{}, fmt.Errorf("%w: an undo bundle needs at least one row", ErrInvalid)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.bundleSeq++
	actor := strings.TrimSpace(actorID)
	if actor == "" {
		actor = "import"
	}
	info := UndoBundle{
		ID: memoryUUID(m.bundleSeq), Status: "active", ImportedRows: len(studentIDs),
		CreatedBy: actor, CreatedAt: time.Now().UTC().Format(time.RFC3339),
	}
	m.bundles[info.ID] = &memoryBundle{
		tenant: strings.TrimSpace(tenantID), branch: strings.TrimSpace(branchID),
		info: info, studentIDs: append([]string(nil), studentIDs...),
	}
	return info, nil
}

// UndoImport removes the students created by one bundle and closes the bundle.
func (m *MemoryStore) UndoImport(
	_ context.Context, tenantID, branchID, actorID, bundleID string, now time.Time,
) (UndoBundle, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	bundle := m.bundles[strings.TrimSpace(bundleID)]
	if bundle == nil || bundle.tenant != tenant || bundle.branch != branch {
		return UndoBundle{}, ErrBundle
	}
	if bundle.info.Status != "active" {
		return UndoBundle{}, ErrUndoConflict
	}
	if now.IsZero() {
		now = time.Now().UTC()
	}
	if created, err := time.Parse(time.RFC3339, bundle.info.CreatedAt); err == nil && now.After(created.Add(UndoWindow)) {
		return UndoBundle{}, ErrUndoExpired
	}
	wanted := make(map[string]bool, len(bundle.studentIDs))
	for _, id := range bundle.studentIDs {
		wanted[id] = true
	}
	key := storeKey(tenant, branch)
	rows := m.rows[key]
	idBucket := m.ids[key]
	removed := 0
	for admission, studentID := range idBucket {
		if wanted[studentID] {
			delete(rows, admission)
			delete(idBucket, admission)
			removed++
		}
	}
	bundle.info.Status = "undone"
	bundle.info.RemovedRows = removed
	bundle.info.UndoneBy = strings.TrimSpace(actorID)
	bundle.info.UndoneAt = time.Now().UTC().Format(time.RFC3339)
	return bundle.info, nil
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
