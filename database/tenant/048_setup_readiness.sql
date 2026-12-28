-- CampusCore v9 tenant migration 048: Setup readiness meter (T-19).
--
-- One branch-scoped document records the guided setup steps and their status
-- (todo, done or skipped), audit events and idempotent operation records.
-- RLS enforces tenant and branch scope; an optimistic version prevents
-- last-write-wins.
BEGIN;

CREATE TABLE school.setup_readiness_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.setup_readiness_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.setup_readiness_state FORCE ROW LEVEL SECURITY;

CREATE POLICY setup_readiness_state_scope ON school.setup_readiness_state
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

REVOKE ALL ON school.setup_readiness_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.setup_readiness_state TO cc_api_runtime;

COMMIT;
