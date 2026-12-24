-- CampusCore v9 tenant migration 032: Payroll core (FAM-09: K-01 to K-04).
--
-- One branch-scoped document holds append-only salary profile history,
-- versioned statutory and tax rules, payroll runs with immutable lines and
-- approval/release evidence, payslip status history, payslip access log,
-- idempotent operation records and an append-only audit trail. The row is
-- tenant and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.payroll_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.payroll_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.payroll_state FORCE ROW LEVEL SECURITY;

CREATE POLICY payroll_state_scope ON school.payroll_state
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

REVOKE ALL ON school.payroll_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.payroll_state TO cc_api_runtime;

COMMIT;
