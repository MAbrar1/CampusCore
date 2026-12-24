-- CampusCore v9 tenant migration 027: timetable, academic calendar and
-- assessment cycles (FAM-04, E-05, E-07, E-08).
--
-- One timetable document per branch holds the published bell schedule and
-- entries, the academic calendar with timings, holidays and closure alerts,
-- assessment cycles with syllabus ranges and datesheets, generated notice
-- drafts, an opaque calendar subscription token and an append-only audit trail.
-- The row is tenant and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.timetable_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.timetable_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.timetable_state FORCE ROW LEVEL SECURITY;

CREATE POLICY timetable_state_scope ON school.timetable_state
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

REVOKE ALL ON school.timetable_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.timetable_state TO cc_api_runtime;

COMMIT;
