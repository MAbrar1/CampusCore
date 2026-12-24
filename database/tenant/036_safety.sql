-- CampusCore v9 tenant migration 036: Safety and wellbeing cases
-- (FAM-13: N-03, N-04, N-05, N-06).
--
-- One branch-scoped document holds the append-only incident register,
-- child-protection cases with steps and evidence, confidential counselling
-- sessions, consent-based health room records (consents, visits, medications,
-- reminders, emergency cards, outbreak flags), an access log for restricted
-- reads and an idempotent operation log. The row is tenant and branch scoped
-- with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.safety_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.safety_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.safety_state FORCE ROW LEVEL SECURITY;

CREATE POLICY safety_state_scope ON school.safety_state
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

REVOKE ALL ON school.safety_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.safety_state TO cc_api_runtime;

COMMIT;
