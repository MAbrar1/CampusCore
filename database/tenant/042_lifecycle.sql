-- CampusCore v9 tenant migration 042: Graduation, alumni and lifecycle
-- (FAM-18: U-01, U-02, U-08).
--
-- One branch-scoped document holds the lifecycle settings, people with their
-- append-only transition history, graduation dry runs and runs, certificates
-- (verification token stored only as a hash), alumni invites, donation
-- receipts (money is posted to the general ledger journals, never to
-- fee_ledger_entries), retention rules, owner-approved purge requests with
-- their proof, audit events and an idempotent operation log. The row is tenant
-- and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.lifecycle_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.lifecycle_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.lifecycle_state FORCE ROW LEVEL SECURITY;

CREATE POLICY lifecycle_state_scope ON school.lifecycle_state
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

REVOKE ALL ON school.lifecycle_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.lifecycle_state TO cc_api_runtime;

COMMIT;
