-- CampusCore v9 tenant migration 047: Student import undo bundles (Z-01).
--
-- One row records the students one commit wrote for a branch, who ran the
-- import, and when it was undone. Undo removes those students once and marks
-- the bundle undone so a second undo removes nothing.
BEGIN;

CREATE TABLE school.import_undo_bundles (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    admissions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(admissions) = 'array'),
    created_by text,
    created_at timestamptz NOT NULL DEFAULT now(),
    undone_at timestamptz,
    undone_by text,
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.import_undo_bundles ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.import_undo_bundles FORCE ROW LEVEL SECURITY;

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

REVOKE ALL ON school.import_undo_bundles FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.import_undo_bundles TO cc_api_runtime;

-- Runtime has no DELETE grant on school.students. This definer function removes
-- only the students of one undo bundle inside the caller's tenant and branch
-- scope, so an import can be undone without widening runtime delete rights.
CREATE FUNCTION school.import_undo_remove_students(p_tenant uuid, p_branch uuid, p_admissions jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = school, pg_temp AS $$
DECLARE removed integer;
BEGIN
  IF NULLIF(current_setting('app.tenant_id', true), '') IS NULL
     OR p_tenant IS DISTINCT FROM NULLIF(current_setting('app.tenant_id', true), '')::uuid THEN
    RAISE EXCEPTION 'tenant scope violation' USING ERRCODE = '42501';
  END IF;
  IF p_branch IS NULL THEN
    RAISE EXCEPTION 'branch scope violation' USING ERRCODE = '42501';
  END IF;
  IF current_setting('app.tenant_admin', true) IS DISTINCT FROM 'true' AND NOT COALESCE(
       p_branch = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]), false) THEN
    RAISE EXCEPTION 'branch scope violation' USING ERRCODE = '42501';
  END IF;
  DELETE FROM school.students s
  USING jsonb_array_elements_text(p_admissions) AS a(admission_number)
  WHERE s.tenant_id = p_tenant AND s.branch_id = p_branch
    AND s.admission_number = a.admission_number;
  GET DIAGNOSTICS removed = ROW_COUNT;
  RETURN removed;
END $$;
REVOKE ALL ON FUNCTION school.import_undo_remove_students(uuid, uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION school.import_undo_remove_students(uuid, uuid, jsonb) TO cc_api_runtime;

COMMIT;
