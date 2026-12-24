-- CampusCore v9 tenant migration 038: Principal and owner dashboards
-- (FAM-15: P-01, P-03, P-06, P-07).
--
-- One branch-scoped document holds dashboard metric snapshots with definitions
-- and source tables, principal console attention items, early-risk radar items
-- with append-only follow-up events, anomaly alerts with append-only reviews,
-- an audit trail and an idempotent operation log. The row is tenant and branch
-- scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.principal_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.principal_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.principal_state FORCE ROW LEVEL SECURITY;

CREATE POLICY principal_state_scope ON school.principal_state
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

REVOKE ALL ON school.principal_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.principal_state TO cc_api_runtime;

COMMIT;
