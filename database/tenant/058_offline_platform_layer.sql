-- CampusCore v9 tenant migration 058: Offline Platform Layer (SLC-004: OF-03, OF-08, OF-15).
--
-- OF-08 stores human-confirmed register/CNIC OCR fields as append-only evidence.
-- OF-15 stores self-test reports as append-only evidence; a report is accepted
-- only when all eight probes ran. Both tables have tenant and branch RLS and
-- refuse update or delete. The helper exposes only the current tenant's latest
-- entitlement snapshot policy so the runtime can check the offline_platform
-- feature and plan permission cap without reading platform tables directly.
BEGIN;

CREATE OR REPLACE FUNCTION school.tenant_offline_entitlement() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, platform
AS $f$
  SELECT jsonb_build_object(
    'planCode', COALESCE(payload_json->>'planCode', ''),
    'features', COALESCE(payload_json->'features', '{}'::jsonb),
    'permissions', COALESCE(payload_json->'permissions', '[]'::jsonb)
  )
  FROM platform.entitlement_snapshots
  WHERE tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  ORDER BY version DESC
  LIMIT 1
$f$;

REVOKE ALL ON FUNCTION school.tenant_offline_entitlement() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION school.tenant_offline_entitlement() TO cc_api_runtime;

CREATE TABLE school.offline_ocr_confirmations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL CHECK (char_length(btrim(operation_id)) > 0),
    document_kind text NOT NULL CHECK (document_kind IN ('register','cnic')),
    fields jsonb NOT NULL CHECK (jsonb_typeof(fields) = 'array' AND jsonb_array_length(fields) > 0),
    payload_hash text NOT NULL CHECK (char_length(payload_hash) = 64),
    actor_user_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX offline_ocr_confirmations_branch_idx
  ON school.offline_ocr_confirmations (tenant_id, branch_id, created_at, id);

CREATE TABLE school.offline_self_test_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL CHECK (char_length(btrim(operation_id)) > 0),
    device_id text NOT NULL DEFAULT '',
    checks jsonb NOT NULL CHECK (jsonb_typeof(checks) = 'array' AND jsonb_array_length(checks) > 0),
    healthy boolean NOT NULL DEFAULT false,
    payload_hash text NOT NULL CHECK (char_length(payload_hash) = 64),
    actor_user_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX offline_self_test_reports_branch_idx
  ON school.offline_self_test_reports (tenant_id, branch_id, created_at DESC, id);

ALTER TABLE school.offline_ocr_confirmations ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.offline_ocr_confirmations FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.offline_ocr_confirmations
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.offline_ocr_confirmations AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

ALTER TABLE school.offline_self_test_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.offline_self_test_reports FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.offline_self_test_reports
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.offline_self_test_reports AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- Append-only: a confirmation or self-test report is evidence and never changes.
CREATE TRIGGER offline_ocr_confirmations_no_mutate
  BEFORE UPDATE OR DELETE ON school.offline_ocr_confirmations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER offline_ocr_confirmations_no_truncate
  BEFORE TRUNCATE ON school.offline_ocr_confirmations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER offline_self_test_reports_no_mutate
  BEFORE UPDATE OR DELETE ON school.offline_self_test_reports
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER offline_self_test_reports_no_truncate
  BEFORE TRUNCATE ON school.offline_self_test_reports
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.offline_ocr_confirmations TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.offline_ocr_confirmations FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.offline_self_test_reports TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.offline_self_test_reports FROM cc_api_runtime;

COMMIT;
