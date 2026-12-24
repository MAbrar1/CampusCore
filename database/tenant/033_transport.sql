-- CampusCore v9 tenant migration 033: Transport routes, tracking and boarding
-- scans (FAM-10: L-01, L-02, L-03).
--
-- One branch-scoped document holds routes with stops, vehicles, drivers, trips,
-- append-only boarding scans, guardian notifications, alerts, fee-change records
-- that start next period, tracking state and an idempotent operation log. The
-- row is tenant and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.transport_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.transport_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.transport_state FORCE ROW LEVEL SECURITY;

CREATE POLICY transport_state_scope ON school.transport_state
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

REVOKE ALL ON school.transport_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.transport_state TO cc_api_runtime;

COMMIT;
