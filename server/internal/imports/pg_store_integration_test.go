//go:build integration

package imports

import (
	"context"
	"errors"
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
	if preview.TotalRows != 4 || preview.ValidRows != 3 || preview.NewRows != 3 || preview.FailedRows != 1 || preview.UndoBundle != nil {
		t.Fatalf("preview report = %+v", preview)
	}
	var bundles int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.import_undo_bundles
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&bundles); err != nil {
		t.Fatalf("bundle count after preview: %v", err)
	}
	if bundles != 0 {
		t.Fatalf("preview created %d undo bundles, want 0", bundles)
	}

	committed, err := imp.Commit(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("commit: %v", err)
	}
	if committed.ImportedRows != 3 || committed.FailedRows != 1 || committed.Chunks != 2 ||
		committed.UndoBundle == nil || committed.UndoBundle.Status != "active" ||
		committed.UndoBundle.ImportedRows != 3 {
		t.Fatalf("commit report = %+v", committed)
	}
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.import_undo_bundles
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&bundles); err != nil {
		t.Fatalf("bundle count after commit: %v", err)
	}
	if bundles != 1 {
		t.Fatalf("commit created %d undo bundles, want 1", bundles)
	}
	rerun, err := imp.Commit(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("rerun: %v", err)
	}
	if rerun.ImportedRows != 0 || rerun.ExistingRows != 3 || rerun.FailedRows != 1 || rerun.UndoBundle != nil {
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

	// Undo removes only the students written by this commit and can run once.
	undone, err := imp.Undo(ctx, tenant, branch, "registrar-1", committed.UndoBundle.ID)
	if err != nil {
		t.Fatalf("undo: %v", err)
	}
	if undone.Status != "undone" || undone.RemovedRows != 3 || undone.UndoneBy != "registrar-1" {
		t.Fatalf("undo result = %+v", undone)
	}
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`,
		tenant, branch).Scan(&count); err != nil {
		t.Fatalf("count after undo: %v", err)
	}
	if count != 0 {
		t.Fatalf("students after undo = %d, want 0", count)
	}
	if _, err := imp.Undo(ctx, tenant, branch, "registrar-1", committed.UndoBundle.ID); !errors.Is(err, ErrUndoConflict) {
		t.Fatalf("second undo = %v, want ErrUndoConflict", err)
	}
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.import_undo_bundles
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&bundles); err != nil {
		t.Fatalf("bundle count after undo: %v", err)
	}
	if bundles != 1 {
		t.Fatalf("undo bundles = %d, want 1 audit row", bundles)
	}

	// After an undo the same file imports cleanly again with a new bundle.
	reimported, err := imp.Commit(ctx, tenant, branch, strings.NewReader(csvText), nil)
	if err != nil {
		t.Fatalf("re-import: %v", err)
	}
	if reimported.ImportedRows != 3 || reimported.UndoBundle == nil ||
		reimported.UndoBundle.ID == committed.UndoBundle.ID {
		t.Fatalf("re-import report = %+v", reimported)
	}
}
