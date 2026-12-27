-- CampusCore v9 tenant migration 044: Hostel and boarding basics
-- (FAM-21: Y-01 room and bed allocation, Y-02 night roll call and lights-out
-- log, Y-03 leave-out and visitor passes).
--
-- One branch-scoped document holds rooms, residents with append-only history,
-- roll-call entries with queued guardian alerts, leave and visitor passes with
-- hashed one-time codes, auditable movements, audit events and an idempotent
-- operation log. RLS enforces tenant and branch scope; an optimistic version
-- prevents last-write-wins.
BEGIN;

CREATE TABLE school.hostel_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.hostel_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.hostel_state FORCE ROW LEVEL SECURITY;

CREATE POLICY hostel_state_scope ON school.hostel_state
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

REVOKE ALL ON school.hostel_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.hostel_state TO cc_api_runtime;

COMMIT;
