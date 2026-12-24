-- CampusCore v9 tenant migration 031: Workload, substitution and duty roster (FAM-08).
--
-- One branch-scoped document holds timetable slots, substitution requests and
-- suggestions, duty assignments, swap requests, teacher alerts, idempotent
-- operation records and an append-only audit trail. The row is tenant and branch
-- scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.workload_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.workload_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.workload_state FORCE ROW LEVEL SECURITY;

CREATE POLICY workload_state_scope ON school.workload_state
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

REVOKE ALL ON school.workload_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.workload_state TO cc_api_runtime;

COMMIT;
