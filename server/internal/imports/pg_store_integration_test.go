//go:build integration

package imports

import (
	"context"
	"strings"
	"testing"

	"campuscore/server/internal/testsupport"
)

func TestPostgresImportIsIdempotentUnderRuntimeRole(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := testsupport.UUID()
	if _, err := owner.Exec(`
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Import Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "imp-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	imp := &Importer{Store: store, ChunkSize: 2}
	ctx := context.Background()
	csvText := TemplateCSV +
		"PG-1,Legal One,Call One,اردو ایک,2026-2027,Grade 5,A,1\n" +
		"PG-2,Legal Two,,,,,\n" +
		"PG-3,Legal Three,Call Three,,2026-2027,Grade 6,B,2\n" +
		",Missing Admission,,,2026-2027,Grade 5,A,9\n"

	preview, err := imp.Preview(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if preview.TotalRows != 4 || preview.ValidRows != 3 || preview.NewRows != 3 || preview.FailedRows != 1 {
		t.Fatalf("preview report = %+v", preview)
	}

	committed, err := imp.Commit(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("commit: %v", err)
	}
	if committed.ImportedRows != 3 || committed.FailedRows != 1 || committed.Chunks != 2 || committed.UndoBundleID == "" {
		t.Fatalf("commit report = %+v", committed)
	}
	rerun, err := imp.Commit(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("rerun: %v", err)
	}
	if rerun.ImportedRows != 0 || rerun.ExistingRows != 3 || rerun.FailedRows != 1 {
		t.Fatalf("rerun report = %+v", rerun)
	}
	var count int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`,
		tenant, branch).Scan(&count); err != nil {
		t.Fatalf("count: %v", err)
	}
	if count != 3 {
		t.Fatalf("stored students = %d, want 3", count)
	}
	var legal, urdu string
	if err := owner.QueryRow(`
		SELECT legal_name, coalesce(urdu_name, '') FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND admission_number = 'PG-1'`,
		tenant, branch).Scan(&legal, &urdu); err != nil {
		t.Fatalf("read PG-1: %v", err)
	}
	if legal != "Legal One" || urdu != "اردو ایک" {
		t.Fatalf("PG-1 = %q / %q", legal, urdu)
	}
	undone, err := imp.Undo(ctx, tenant, branch, "registrar-1", committed.UndoBundleID)
	if err != nil || undone.RemovedRows != 3 || undone.AlreadyUndone {
		t.Fatalf("undo = %+v, %v", undone, err)
	}
	again, err := imp.Undo(ctx, tenant, branch, "registrar-1", committed.UndoBundleID)
	if err != nil || again.RemovedRows != 0 || !again.AlreadyUndone {
		t.Fatalf("second undo = %+v, %v", again, err)
	}
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`,
		tenant, branch).Scan(&count); err != nil {
		t.Fatalf("count after undo: %v", err)
	}
	if count != 0 {
		t.Fatalf("stored students after undo = %d, want 0", count)
	}
	var undoneBy string
	if err := owner.QueryRow(`
		SELECT coalesce(undone_by, '') FROM school.import_undo_bundles
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, committed.UndoBundleID).Scan(&undoneBy); err != nil {
		t.Fatalf("read bundle: %v", err)
	}
	if undoneBy != "registrar-1" {
		t.Fatalf("undone_by = %q", undoneBy)
	}
}
