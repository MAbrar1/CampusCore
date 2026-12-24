-- CampusCore v9 tenant migration 026: academics diary, grading presets and
-- report cards (FAM-03, E-01, E-03, E-04).
--
-- One academics document per branch holds the editable grading scheme, diary
-- entries authored offline or online, published report card snapshots with
-- verification tokens and an append-only audit trail. The row is tenant and
-- branch scoped with RLS and an optimistic version so two devices cannot
-- silently overwrite each other.
BEGIN;

CREATE TABLE school.academics_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.academics_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.academics_state FORCE ROW LEVEL SECURITY;

CREATE POLICY academics_state_scope ON school.academics_state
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

REVOKE ALL ON school.academics_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.academics_state TO cc_api_runtime;

COMMIT;
