-- CampusCore v9 tenant migration 028: exam operations and integrity
-- (FAM-05, E-10, E-11, E-14, E-15, E-31, X-05, X-06).
--
-- One exam document per branch holds papers with encrypted vault payloads,
-- seating and invigilation plans, versioned accommodations, attendance, grace
-- and moderation policy plus applications, moderation cases, rechecks and
-- mark-change records, released sessions, custody bundles and holds, access
-- logs, a tamper-evident hash-chained evidence log, idempotent operation
-- records and an append-only audit trail.
-- The row is tenant and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.exam_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.exam_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.exam_state FORCE ROW LEVEL SECURITY;

CREATE POLICY exam_state_scope ON school.exam_state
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

REVOKE ALL ON school.exam_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.exam_state TO cc_api_runtime;

COMMIT;
