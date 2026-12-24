-- CampusCore v9 tenant migration 034: Stores, uniform and canteen
-- (FAM-11: M-01, M-02, M-05, M-06).
--
-- One branch-scoped document holds suppliers, items, append-only stock
-- movements and sales, pre-orders, canteen menu, allergy declarations,
-- append-only canteen wallet ledger and limits, reorder suggestions and an
-- idempotent operation log. Stock and wallet balances are derived from those
-- append-only lists. The row is tenant and branch scoped with RLS and an
-- optimistic version.
BEGIN;

CREATE TABLE school.stores_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.stores_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.stores_state FORCE ROW LEVEL SECURITY;

CREATE POLICY stores_state_scope ON school.stores_state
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

REVOKE ALL ON school.stores_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.stores_state TO cc_api_runtime;

COMMIT;
