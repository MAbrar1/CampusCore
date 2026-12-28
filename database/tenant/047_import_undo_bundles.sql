-- CampusCore v9 tenant migration 047: import undo bundles (Z-01, module Z
-- acceptance scenario 1).
--
-- A commit of imported students creates one undo bundle that lists the
-- students written by that commit. Undoing the bundle deletes only those
-- students and marks the bundle undone once; the bundle rows stay as an audit
-- record. A restrictive DELETE policy on school.students allows deletes only
-- while a bundle is active and named in the transaction-local setting
-- app.import_undo_bundle, so the runtime role cannot delete other students.
BEGIN;

CREATE TABLE school.import_undo_bundles (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    created_by text NOT NULL CHECK (length(btrim(created_by)) > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    imported_rows integer NOT NULL CHECK (imported_rows > 0),
    status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'undone')),
    undone_by text,
    undone_at timestamptz,
    UNIQUE (tenant_id, branch_id, id),
    CHECK (
      (status = 'active' AND undone_by IS NULL AND undone_at IS NULL)
      OR (status = 'undone' AND undone_by IS NOT NULL AND undone_at IS NOT NULL)
    ),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.import_undo_bundle_students (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    bundle_id uuid NOT NULL,
    student_id uuid NOT NULL,
    PRIMARY KEY (bundle_id, student_id),
    FOREIGN KEY (tenant_id, branch_id, bundle_id)
      REFERENCES school.import_undo_bundles(tenant_id, branch_id, id)
);

CREATE INDEX import_undo_bundle_students_student_idx
  ON school.import_undo_bundle_students (tenant_id, branch_id, student_id);

ALTER TABLE school.import_undo_bundles ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.import_undo_bundles FORCE ROW LEVEL SECURITY;
ALTER TABLE school.import_undo_bundle_students ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.import_undo_bundle_students FORCE ROW LEVEL SECURITY;

CREATE POLICY import_undo_bundles_scope ON school.import_undo_bundles
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE POLICY import_undo_bundle_students_scope ON school.import_undo_bundle_students
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

REVOKE ALL ON school.import_undo_bundles FROM cc_api_runtime;
REVOKE ALL ON school.import_undo_bundle_students FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.import_undo_bundles TO cc_api_runtime;
GRANT SELECT, INSERT ON school.import_undo_bundle_students TO cc_api_runtime;

-- Runtime may delete students only when a transaction names an active bundle
-- that contains that student; ordinary deletes are refused by RLS.
GRANT DELETE ON school.students TO cc_api_runtime;
CREATE POLICY students_import_undo_delete ON school.students AS RESTRICTIVE FOR DELETE
USING (
  EXISTS (
    SELECT 1
    FROM school.import_undo_bundle_students bs
    JOIN school.import_undo_bundles b
      ON b.tenant_id = bs.tenant_id
     AND b.branch_id = bs.branch_id
     AND b.id = bs.bundle_id
    WHERE bs.tenant_id = students.tenant_id
      AND bs.branch_id = students.branch_id
      AND bs.student_id = students.id
      AND b.status = 'active'
      AND b.id::text = NULLIF(current_setting('app.import_undo_bundle', true), '')
  )
);

COMMIT;
