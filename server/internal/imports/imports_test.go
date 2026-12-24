package imports

import (
	"bytes"
	"context"
	"encoding/csv"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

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
