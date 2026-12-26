-- CampusCore v9 tenant migration 043: Multi-branch operations
-- (FAM-20: MB-01 group dashboard and branch comparison, MB-03 student transfer
-- between branches, MB-05 inter-branch ledger and consolidated books, MB-07
-- group fee structures with branch overrides).
--
-- One tenant-scoped document holds the latest branch figures, transfers (with
-- paired ledger entries, two approvals and moved student history), the
-- inter-branch ledger (paired entries and netted balances), group fee
-- structures with controlled branch overrides, audit events and an idempotent
-- operation log. The document spans the tenant's branches, so RLS isolates
-- tenants; the API checks the multibranch permissions and each branch id on
-- every command. An optimistic version prevents last-write-wins.
BEGIN;

CREATE TABLE school.multi_branch_state (
    tenant_id uuid PRIMARY KEY,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school.multi_branch_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.multi_branch_state FORCE ROW LEVEL SECURITY;

CREATE POLICY multi_branch_state_tenant ON school.multi_branch_state
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
);

REVOKE ALL ON school.multi_branch_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.multi_branch_state TO cc_api_runtime;

COMMIT;
