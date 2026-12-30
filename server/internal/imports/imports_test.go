package imports

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/csv"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	testTenant = "tenant-1"
	testBranch = "branch-1"
)

func fixtureCSV(t *testing.T) (string, []int) {
	t.Helper()
	var b strings.Builder
	w := csv.NewWriter(&b)
	if err := w.Write([]string{
		FieldAdmissionNumber, FieldLegalName, FieldCallName, FieldUrduName,
		FieldAcademicYear, FieldClassLabel, FieldSectionLabel, FieldRollNumber,
	}); err != nil {
		t.Fatal(err)
	}
	badRows := []int{11, 346, 901, 1401, 1778}
	for i := 1; i <= 2000; i++ {
		row := []string{
			"ADM-" + strconv.Itoa(10000 + i)[1:],
			"Learner " + strconv.Itoa(i),
			"Call " + strconv.Itoa(i),
			"اردو " + strconv.Itoa(i),
			"2026-2027",
			"Grade 5",
			"A",
			strconv.Itoa(i),
		}
		switch i {
		case 10: // row 11: legal name is required
			row[1] = ""
		case 345: // row 346: roll must be 1 to 6 digits
			row[7] = "12A"
		case 900: // row 901: admission number is required
			row[0] = ""
		case 1400: // row 1401: duplicate admission in this file (first at row 6)
			row[0] = "ADM-0005"
		case 1777: // row 1778: class set without section and roll
			row[5] = "Grade 5"
			row[6] = ""
			row[7] = ""
		}
		if err := w.Write(row); err != nil {
			t.Fatal(err)
		}
	}
	w.Flush()
	if err := w.Error(); err != nil {
		t.Fatal(err)
	}
	return b.String(), badRows
}

func TestImportTwoThousandRowsWithFiveBadAndIdempotentRerun(t *testing.T) {
	data, wantBadRows := fixtureCSV(t)
	store := NewMemoryStore()
	imp := &Importer{Store: store, ChunkSize: 100}
	ctx := context.Background()

	preview, err := imp.Preview(ctx, testTenant, testBranch, strings.NewReader(data), nil)
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if !preview.DryRun || preview.TotalRows != 2000 || preview.ValidRows != 1995 ||
		preview.NewRows != 1995 || preview.ExistingRows != 0 || preview.ImportedRows != 0 ||
		preview.FailedRows != 5 || preview.Chunks != 0 {
		t.Fatalf("preview report = %+v", preview)
	}
	if store.Count(testTenant, testBranch) != 0 {
		t.Fatal("preview wrote rows")
	}
	if len(preview.Errors) != 5 {
		t.Fatalf("preview errors = %d, want 5: %+v", len(preview.Errors), preview.Errors)
	}
	for i, wantRow := range wantBadRows {
		got := preview.Errors[i]
		if got.Row != wantRow || strings.TrimSpace(got.Reason) == "" {
			t.Fatalf("error %d = %+v, want row %d with a reason", i, got, wantRow)
		}
	}
	errCSV := preview.ErrorCSV()
	if !strings.Contains(errCSV, "row,admission_number,reason\n") ||
		!strings.Contains(errCSV, "11,") || !strings.Contains(errCSV, "901,") {
		t.Fatalf("error CSV = %q", errCSV)
	}

	committed, err := imp.Commit(ctx, testTenant, testBranch, strings.NewReader(data), nil)
	if err != nil {
		t.Fatalf("commit: %v", err)
	}
	if committed.DryRun || committed.TotalRows != 2000 || committed.ValidRows != 1995 ||
		committed.NewRows != 1995 || committed.ExistingRows != 0 ||
		committed.ImportedRows != 1995 || committed.FailedRows != 5 || committed.Chunks != 20 {
		t.Fatalf("commit report = %+v", committed)
	}
	if got := store.Count(testTenant, testBranch); got != 1995 {
		t.Fatalf("stored rows = %d, want 1995", got)
	}
	stored, ok := store.Get(testTenant, testBranch, "ADM-0001")
	if !ok || stored.LegalName != "Learner 1" || stored.CallName != "Call 1" ||
		stored.UrduName != "اردو 1" || stored.RollNumber != "1" {
		t.Fatalf("stored first row = %+v (found %v)", stored, ok)
	}

	rerun, err := imp.Commit(ctx, testTenant, testBranch, strings.NewReader(data), nil)
	if err != nil {
		t.Fatalf("rerun: %v", err)
	}
	if rerun.ImportedRows != 0 || rerun.ExistingRows != 1995 || rerun.NewRows != 0 ||
		rerun.FailedRows != 5 || rerun.Chunks != 0 {
		t.Fatalf("rerun report = %+v", rerun)
	}
	if got := store.Count(testTenant, testBranch); got != 1995 {
		t.Fatalf("stored rows after rerun = %d, want 1995", got)
	}
}

func TestMappingAndMalformedFile(t *testing.T) {
	store := NewMemoryStore()
	imp := &Importer{Store: store}
	csvText := "Adm #,Student Name,Preferred,Urdu,Year,Grade,Sec,Roll\n" +
		"ADM-1,Legal One,Call One,اردو,2026-2027,Grade 5,A,1\n"
	mapping := map[string]string{
		"Adm #":        FieldAdmissionNumber,
		"Student Name": FieldLegalName,
		"Preferred":    FieldCallName,
		"Urdu":         FieldUrduName,
		"Year":         FieldAcademicYear,
		"Grade":        FieldClassLabel,
		"Sec":          FieldSectionLabel,
		"Roll":         FieldRollNumber,
	}
	report, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(csvText), mapping)
	if err != nil {
		t.Fatalf("mapped preview: %v", err)
	}
	if report.TotalRows != 1 || report.ValidRows != 1 || report.NewRows != 1 || report.FailedRows != 0 {
		t.Fatalf("mapped report = %+v", report)
	}

	if _, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(csvText),
		map[string]string{"Adm #": FieldAdmissionNumber}); !errors.Is(err, ErrMapping) {
		t.Fatalf("missing legal mapping error = %v, want ErrMapping", err)
	}
	if _, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(csvText),
		map[string]string{"Adm #": FieldAdmissionNumber, "Student Name": FieldLegalName, "Preferred": "bogus"}); !errors.Is(err, ErrMapping) {
		t.Fatalf("unknown target error = %v, want ErrMapping", err)
	}
	if _, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(csvText),
		map[string]string{"Adm #": FieldLegalName, "Student Name": FieldLegalName}); !errors.Is(err, ErrMapping) {
		t.Fatalf("duplicate target error = %v, want ErrMapping", err)
	}
	if _, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(
		"admission_number,legal_name\n\"unterminated\n"), nil); !errors.Is(err, ErrFile) {
		t.Fatalf("malformed CSV error = %v, want ErrFile", err)
	}
}

func TestValidationLimitsAndScope(t *testing.T) {
	store := NewMemoryStore()
	imp := &Importer{Store: store}
	longName := strings.Repeat("a", 201)
	csvText := TemplateCSV +
		"ADM-1," + longName + ",Call,,2026-2027,,,\n" +
		"ADM-2,Legal Two,Call,,2026-2027,,,\n"
	report, err := imp.Preview(context.Background(), testTenant, testBranch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if report.TotalRows != 2 || report.ValidRows != 1 || report.FailedRows != 1 || len(report.Errors) != 1 {
		t.Fatalf("report = %+v", report)
	}
	if report.Errors[0].Row != 2 || !strings.Contains(report.Errors[0].Reason, "200") {
		t.Fatalf("error = %+v", report.Errors[0])
	}
	if _, err := imp.Preview(context.Background(), "", testBranch, strings.NewReader(csvText), nil); !errors.Is(err, ErrScope) {
		t.Fatalf("missing tenant error = %v, want ErrScope", err)
	}
	if _, err := imp.Preview(context.Background(), testTenant, testBranch, nil, nil); !errors.Is(err, ErrFile) {
		t.Fatalf("nil reader error = %v, want ErrFile", err)
	}
	if _, _, err := postgresScope("tenant-1", "branch-1"); !errors.Is(err, ErrScope) {
		t.Fatalf("non-UUID scope error = %v, want ErrScope", err)
	}
	tenant, branch, err := postgresScope("00000000-0000-0000-0000-0000000000a1", "00000000-0000-0000-0000-0000000000b1")
	if err != nil || tenant == "" || branch == "" {
		t.Fatalf("valid UUID scope = %q, %q, %v", tenant, branch, err)
	}
}

type fixedImportAuth struct{ p *httpx.Principal }

func (a fixedImportAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func importPrincipal(permissions ...string) *httpx.Principal {
	return &httpx.Principal{
		Subject: "registrar-1", TenantID: testTenant, Branches: []string{testBranch},
		Permissions: permissions,
	}
}

func importHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, logger)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, logger, fixedImportAuth{p}, 8<<20)
}

func sendImport(t *testing.T, h http.Handler, path string, body map[string]any) (int, map[string]any) {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s: %v (%s)", path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func num(v any) int {
	if f, ok := v.(float64); ok {
		return int(f)
	}
	return -1
}

func xmlEscape(value string) string {
	var b bytes.Buffer
	_ = xml.EscapeText(&b, []byte(value))
	return b.String()
}

func testColumnRef(col int) string {
	name := ""
	for col > 0 {
		col--
		name = string(rune('A'+col%26)) + name
		col /= 26
	}
	return name
}

// buildXLSX writes a minimal XLSX zip with shared strings, optional merged
// cells and one worksheet. Row and column numbers are 1-based.
func buildXLSX(t *testing.T, rows map[int]map[int]string, merges []string) []byte {
	t.Helper()
	rowNumbers := make([]int, 0, len(rows))
	for row := range rows {
		rowNumbers = append(rowNumbers, row)
	}
	sort.Ints(rowNumbers)
	index := map[string]int{}
	stringsList := []string{}
	intern := func(value string) int {
		if i, ok := index[value]; ok {
			return i
		}
		i := len(stringsList)
		index[value] = i
		stringsList = append(stringsList, value)
		return i
	}
	var sheet strings.Builder
	sheet.WriteString(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>`)
	for _, rowNumber := range rowNumbers {
		cells := rows[rowNumber]
		colNumbers := make([]int, 0, len(cells))
		for col := range cells {
			colNumbers = append(colNumbers, col)
		}
		sort.Ints(colNumbers)
		sheet.WriteString(fmt.Sprintf(`<row r="%d">`, rowNumber))
		for _, col := range colNumbers {
			ref := testColumnRef(col) + strconv.Itoa(rowNumber)
			sheet.WriteString(fmt.Sprintf(`<c r="%s" t="s"><v>%d</v></c>`, ref, intern(cells[col])))
		}
		sheet.WriteString(`</row>`)
	}
	sheet.WriteString(`</sheetData>`)
	if len(merges) > 0 {
		sheet.WriteString(fmt.Sprintf(`<mergeCells count="%d">`, len(merges)))
		for _, ref := range merges {
			sheet.WriteString(fmt.Sprintf(`<mergeCell ref="%s"/>`, xmlEscape(ref)))
		}
		sheet.WriteString(`</mergeCells>`)
	}
	sheet.WriteString(`</worksheet>`)

	var shared strings.Builder
	shared.WriteString(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">`)
	for _, value := range stringsList {
		shared.WriteString(`<si><t xml:space="preserve">` + xmlEscape(value) + `</t></si>`)
	}
	shared.WriteString(`</sst>`)

	var buf bytes.Buffer
	w := zip.NewWriter(&buf)
	for name, body := range map[string]string{
		"xl/sharedStrings.xml":     shared.String(),
		"xl/worksheets/sheet1.xml": sheet.String(),
	} {
		f, err := w.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := f.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func urduSpreadsheet(t *testing.T) []byte {
	t.Helper()
	return buildXLSX(t, map[int]map[int]string{
		1: {1: "فہرست طلباء"},
		2: {
			1: "داخلہ نمبر", 2: "طالب علم کا نام", 3: "عرفی نام", 4: "اردو نام",
			5: "تعلیمی سال", 6: "کلاس", 7: "سیکشن", 8: "رول نمبر",
		},
		3: {
			1: "ADM-701", 2: "محمد علی", 3: "Muhammad Ali", 4: "محمد علی",
			5: "2026-2027", 6: "Grade 5", 7: "A", 8: "1",
		},
		4: {
			1: "ADM-702", 2: "Sara Khan", 3: "Sara", 4: "سارہ خان",
			6: "Grade 5", 7: "A", 8: "2",
		},
	}, []string{"A1:H1", "E3:E4"})
}

func TestSpreadsheetMergedMixedUrduSuggestionsAndUndoBundle(t *testing.T) {
	data := urduSpreadsheet(t)
	analysis, err := AnalyzeSpreadsheet(data)
	if err != nil {
		t.Fatalf("analyze spreadsheet: %v", err)
	}
	if analysis.Format != "xlsx" || len(analysis.Headers) != 8 || analysis.MergedCells != 2 ||
		len(analysis.Suggestions) != 8 || len(analysis.MissingRequired) != 0 {
		t.Fatalf("analysis = %+v", analysis)
	}
	bySource := map[string]MappingSuggestion{}
	for _, item := range analysis.Suggestions {
		bySource[item.Source] = item
	}
	for source, target := range map[string]string{
		"داخلہ نمبر": FieldAdmissionNumber, "طالب علم کا نام": FieldLegalName,
		"عرفی نام": FieldCallName, "اردو نام": FieldUrduName,
		"تعلیمی سال": FieldAcademicYear, "کلاس": FieldClassLabel,
		"سیکشن": FieldSectionLabel, "رول نمبر": FieldRollNumber,
	} {
		if bySource[source].Target != target || bySource[source].Confidence == "" {
			t.Fatalf("suggestion %q = %+v, want %s", source, bySource[source], target)
		}
	}

	table, err := parseXLSX(data)
	if err != nil {
		t.Fatalf("parse spreadsheet: %v", err)
	}
	mapping := DefaultMapping(table.header)
	store := NewMemoryStore()
	imp := &Importer{Store: store}
	ctx := context.Background()

	preview, err := imp.PreviewTable(ctx, testTenant, testBranch, table, mapping)
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if !preview.DryRun || preview.TotalRows != 2 || preview.ValidRows != 2 || preview.NewRows != 2 ||
		preview.ImportedRows != 0 || preview.FailedRows != 0 || preview.UndoBundle != nil {
		t.Fatalf("preview report = %+v", preview)
	}
	if store.Count(testTenant, testBranch) != 0 {
		t.Fatal("preview wrote rows or a bundle")
	}

	committed, err := imp.CommitTable(ctx, testTenant, testBranch, "registrar-1", table, mapping)
	if err != nil {
		t.Fatalf("commit: %v", err)
	}
	if committed.ImportedRows != 2 || committed.UndoBundle == nil ||
		committed.UndoBundle.Status != "active" || committed.UndoBundle.ImportedRows != 2 ||
		committed.UndoBundle.CreatedBy != "registrar-1" {
		t.Fatalf("commit report = %+v", committed)
	}
	if got := store.Count(testTenant, testBranch); got != 2 {
		t.Fatalf("stored rows = %d, want 2", got)
	}
	mergedRow, ok := store.Get(testTenant, testBranch, "ADM-702")
	if !ok || mergedRow.LegalName != "Sara Khan" || mergedRow.UrduName != "سارہ خان" ||
		mergedRow.AcademicYear != "2026-2027" {
		t.Fatalf("merged row = %+v (found %v)", mergedRow, ok)
	}

	undone, err := imp.Undo(ctx, testTenant, testBranch, "registrar-1", committed.UndoBundle.ID)
	if err != nil {
		t.Fatalf("undo: %v", err)
	}
	if undone.Status != "undone" || undone.RemovedRows != 2 || undone.UndoneBy != "registrar-1" {
		t.Fatalf("undo result = %+v", undone)
	}
	if got := store.Count(testTenant, testBranch); got != 0 {
		t.Fatalf("stored rows after undo = %d, want 0", got)
	}
	if _, err := imp.Undo(ctx, testTenant, testBranch, "registrar-1", committed.UndoBundle.ID); !errors.Is(err, ErrUndoConflict) {
		t.Fatalf("second undo = %v, want ErrUndoConflict", err)
	}
	if _, err := imp.Undo(ctx, testTenant, "other-branch", "registrar-1", committed.UndoBundle.ID); !errors.Is(err, ErrBundle) {
		t.Fatalf("other branch undo = %v, want ErrBundle", err)
	}
	if _, err := imp.Undo(ctx, testTenant, testBranch, "registrar-1", "not-a-uuid"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid bundle id = %v, want ErrInvalid", err)
	}
}

func TestUndoWindowExpiresAfter24Hours(t *testing.T) {
	store := NewMemoryStore()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, logger)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	h := httpx.Chain(mux, logger, fixedImportAuth{importPrincipal(ActionImport)}, 8<<20)
	body := map[string]any{
		"branchId": testBranch,
		"csv":      TemplateCSV + "ADM-1,Legal One\n",
	}
	code, committed := sendImport(t, h, "/v1/imports/students/commit", body)
	if code != http.StatusOK {
		t.Fatalf("commit status %d: %v", code, committed)
	}
	bundle, ok := committed["undoBundle"].(map[string]any)
	if !ok || bundle["id"] == "" {
		t.Fatalf("commit bundle = %v, want an active bundle", committed["undoBundle"])
	}
	bundleID := bundle["id"].(string)

	srv.Importer.Now = func() time.Time { return time.Now().UTC().Add(25 * time.Hour) }
	code, expired := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": bundleID,
	})
	if code != http.StatusConflict || expired["code"] != "undo_window_expired" {
		t.Fatalf("expired undo status %d: %v", code, expired)
	}
	if got := store.Count(testTenant, testBranch); got != 1 {
		t.Fatalf("stored rows after refused undo = %d, want 1", got)
	}

	srv.Importer.Now = nil
	code, undone := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": bundleID,
	})
	if code != http.StatusOK || num(undone["removedRows"]) != 1 {
		t.Fatalf("in-window undo status %d: %v", code, undone)
	}
}

func TestAnalyzeCSVMixedAliasesAndMissingRequired(t *testing.T) {
	analysis, err := AnalyzeCSV(strings.NewReader("داخلہ نمبر,Student Name,Preferred\nADM-1,Legal One,Call One\n"))
	if err != nil {
		t.Fatalf("analyze csv: %v", err)
	}
	if analysis.Format != "csv" || analysis.MergedCells != 0 || len(analysis.Suggestions) != 3 ||
		len(analysis.MissingRequired) != 0 {
		t.Fatalf("analysis = %+v", analysis)
	}
	missing, err := AnalyzeCSV(strings.NewReader("Code,Note\nADM-1,Hello\n"))
	if err != nil {
		t.Fatalf("analyze unknown csv: %v", err)
	}
	if len(missing.Suggestions) != 0 || len(missing.MissingRequired) != 2 {
		t.Fatalf("missing analysis = %+v", missing)
	}
}

func TestImportHTTPPreviewCommitIdempotencyAndPermissions(t *testing.T) {
	store := NewMemoryStore()
	writer := importPrincipal(ActionImport)
	csvText := TemplateCSV +
		"ADM-1,Legal One,,,2026-2027,Grade 5,A,1\n" +
		"ADM-2,Legal Two\n"
	body := map[string]any{"branchId": testBranch, "csv": csvText}

	code, preview := sendImport(t, importHandler(t, writer, store), "/v1/imports/students/preview", body)
	if code != http.StatusOK || preview["dryRun"] != true || num(preview["totalRows"]) != 2 ||
		num(preview["newRows"]) != 2 || num(preview["importedRows"]) != 0 {
		t.Fatalf("preview status %d: %v", code, preview)
	}
	if store.Count(testTenant, testBranch) != 0 {
		t.Fatal("preview route wrote rows")
	}

	code, committed := sendImport(t, importHandler(t, writer, store), "/v1/imports/students/commit", body)
	if code != http.StatusOK || committed["dryRun"] != false || num(committed["importedRows"]) != 2 {
		t.Fatalf("commit status %d: %v", code, committed)
	}
	code, rerun := sendImport(t, importHandler(t, writer, store), "/v1/imports/students/commit", body)
	if code != http.StatusOK || num(rerun["importedRows"]) != 0 || num(rerun["existingRows"]) != 2 {
		t.Fatalf("rerun status %d: %v", code, rerun)
	}
	if store.Count(testTenant, testBranch) != 2 {
		t.Fatalf("store count = %d, want 2", store.Count(testTenant, testBranch))
	}

	code, denied := sendImport(t, importHandler(t, importPrincipal(), store), "/v1/imports/students/preview", body)
	if code != http.StatusForbidden {
		t.Fatalf("no permission status %d: %v", code, denied)
	}
	platform := &httpx.Principal{Subject: "operator", Platform: true, Permissions: []string{"*"}}
	code, denied = sendImport(t, importHandler(t, platform, store), "/v1/imports/students/preview", body)
	if code != http.StatusForbidden || denied["code"] != "tenant_scope" {
		t.Fatalf("platform status %d: %v", code, denied)
	}
	otherBranch := importPrincipal(ActionImport)
	otherBranch.Branches = []string{"branch-2"}
	code, denied = sendImport(t, importHandler(t, otherBranch, store), "/v1/imports/students/preview", body)
	if code != http.StatusForbidden || denied["code"] != "branch_scope" {
		t.Fatalf("other branch status %d: %v", code, denied)
	}
	badMapping := map[string]any{
		"branchId": testBranch, "csv": csvText,
		"mapping": map[string]string{"Admission No.": FieldAdmissionNumber},
	}
	code, bad := sendImport(t, importHandler(t, writer, store), "/v1/imports/students/preview", badMapping)
	if code != http.StatusBadRequest || bad["code"] != "invalid_mapping" {
		t.Fatalf("bad mapping status %d: %v", code, bad)
	}
	trailing := httptest.NewRequest(http.MethodPost, "/v1/imports/students/preview",
		strings.NewReader(`{"branchId":"branch-1","csv":""}{"extra":true}`))
	trailingRec := httptest.NewRecorder()
	importHandler(t, writer, store).ServeHTTP(trailingRec, trailing)
	if trailingRec.Code != http.StatusBadRequest || !strings.Contains(trailingRec.Body.String(), "invalid_request") {
		t.Fatalf("trailing JSON status %d: %s", trailingRec.Code, trailingRec.Body.String())
	}
}

func TestImportHTTPAnalyzeSpreadsheetCommitAndUndo(t *testing.T) {
	data := urduSpreadsheet(t)
	encoded := base64.StdEncoding.EncodeToString(data)
	table, err := parseXLSX(data)
	if err != nil {
		t.Fatal(err)
	}
	mapping := DefaultMapping(table.header)
	store := NewMemoryStore()
	writer := importPrincipal(ActionImport)
	h := importHandler(t, writer, store)
	base := map[string]any{"branchId": testBranch, "spreadsheetBase64": encoded}

	code, analysis := sendImport(t, h, "/v1/imports/students/analyze", base)
	if code != http.StatusOK || analysis["format"] != "xlsx" || num(analysis["mergedCells"]) != 2 ||
		len(analysis["headers"].([]any)) != 8 || len(analysis["suggestions"].([]any)) != 8 {
		t.Fatalf("analyze status %d: %v", code, analysis)
	}
	if missing, ok := analysis["missingRequired"].([]any); !ok || len(missing) != 0 {
		t.Fatalf("missingRequired = %v", analysis["missingRequired"])
	}

	code, preview := sendImport(t, h, "/v1/imports/students/preview", base)
	if code != http.StatusOK || preview["dryRun"] != true || num(preview["totalRows"]) != 2 ||
		num(preview["newRows"]) != 2 || num(preview["importedRows"]) != 0 {
		t.Fatalf("preview status %d: %v", code, preview)
	}
	if _, hasBundle := preview["undoBundle"]; hasBundle {
		t.Fatalf("preview returned an undo bundle: %v", preview)
	}
	if store.Count(testTenant, testBranch) != 0 {
		t.Fatal("preview wrote rows")
	}

	base["mapping"] = mapping
	code, committed := sendImport(t, h, "/v1/imports/students/commit", base)
	if code != http.StatusOK || num(committed["importedRows"]) != 2 {
		t.Fatalf("commit status %d: %v", code, committed)
	}
	bundle, ok := committed["undoBundle"].(map[string]any)
	if !ok || bundle["status"] != "active" || num(bundle["importedRows"]) != 2 || bundle["createdBy"] != "registrar-1" {
		t.Fatalf("undo bundle = %v", committed["undoBundle"])
	}
	bundleID, _ := bundle["id"].(string)
	if bundleID == "" {
		t.Fatalf("bundle id = %v", bundle["id"])
	}

	code, undone := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": bundleID,
	})
	if code != http.StatusOK || undone["status"] != "undone" || num(undone["removedRows"]) != 2 ||
		undone["undoneBy"] != "registrar-1" {
		t.Fatalf("undo status %d: %v", code, undone)
	}
	if store.Count(testTenant, testBranch) != 0 {
		t.Fatal("undo left imported rows")
	}

	code, again := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": bundleID,
	})
	if code != http.StatusConflict || again["code"] != "bundle_already_undone" {
		t.Fatalf("second undo status %d: %v", code, again)
	}
	code, missing := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": "44444444-4444-4444-8444-444444444444",
	})
	if code != http.StatusNotFound || missing["code"] != "not_found" {
		t.Fatalf("missing bundle status %d: %v", code, missing)
	}
	code, bad := sendImport(t, h, "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": "not-a-uuid",
	})
	if code != http.StatusBadRequest || bad["code"] != "invalid_request" {
		t.Fatalf("bad bundle id status %d: %v", code, bad)
	}

	// Analyze and undo keep the students.write permission and branch scope checks.
	otherBranch := importPrincipal(ActionImport)
	otherBranch.Branches = []string{"branch-2"}
	code, denied := sendImport(t, importHandler(t, otherBranch, store), "/v1/imports/students/analyze", base)
	if code != http.StatusForbidden || denied["code"] != "branch_scope" {
		t.Fatalf("cross-branch analyze status %d: %v", code, denied)
	}
	code, denied = sendImport(t, importHandler(t, importPrincipal(), store), "/v1/imports/students/undo", map[string]any{
		"branchId": testBranch, "bundleId": bundleID,
	})
	if code != http.StatusForbidden {
		t.Fatalf("no-permission undo status %d: %v", code, denied)
	}
	code, badSource := sendImport(t, h, "/v1/imports/students/analyze", map[string]any{
		"branchId": testBranch, "csv": TemplateCSV, "spreadsheetBase64": encoded,
	})
	if code != http.StatusBadRequest || badSource["code"] != "invalid_csv" {
		t.Fatalf("both sources status %d: %v", code, badSource)
	}
}

func TestSpreadsheetRejectsOversizedRanges(t *testing.T) {
	header := map[int]string{0: FieldAdmissionNumber, 1: FieldLegalName}
	tooManyRows := buildXLSX(t, map[int]map[int]string{
		1:                      header,
		maxSpreadsheetRows + 1: {0: "ADM-1", 1: "Learner"},
	}, nil)
	if _, err := AnalyzeSpreadsheet(tooManyRows); !errors.Is(err, ErrFile) {
		t.Fatalf("oversized rows error = %v, want ErrFile", err)
	}
	tooWide := buildXLSX(t, map[int]map[int]string{
		1: header,
		2: {0: "ADM-1", 1: "Learner", maxSpreadsheetCols + 1: "x"},
	}, nil)
	if _, err := AnalyzeSpreadsheet(tooWide); !errors.Is(err, ErrFile) {
		t.Fatalf("oversized columns error = %v, want ErrFile", err)
	}
}

func TestWorksheetNamesSortNaturally(t *testing.T) {
	names := []string{"xl/worksheets/sheet10.xml", "xl/worksheets/sheet2.xml", "xl/worksheets/sheet1.xml"}
	sortSheetNames(names)
	want := []string{"xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml", "xl/worksheets/sheet10.xml"}
	for i := range want {
		if names[i] != want[i] {
			t.Fatalf("sorted sheet names = %v, want %v", names, want)
		}
	}
}
