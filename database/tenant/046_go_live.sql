-- CampusCore v9 tenant migration 046: Go-live readiness gates and parallel-run
-- reconciliation (FAM-22: Z-02 go-live readiness gates, Z-03 parallel-run
-- reconciliation console).
--
-- One branch-scoped document holds the readiness gate checklist, the T-19
-- readiness meter reading, owner sign-off and rollback plan, the cut-over
-- record, daily parallel-run comparisons with differences and explanations,
-- audit events and an idempotent operation log. RLS enforces tenant and branch
-- scope; an optimistic version prevents last-write-wins.
BEGIN;

CREATE TABLE school.go_live_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.go_live_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.go_live_state FORCE ROW LEVEL SECURITY;

CREATE POLICY go_live_state_scope ON school.go_live_state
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

REVOKE ALL ON school.go_live_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.go_live_state TO cc_api_runtime;

COMMIT;
