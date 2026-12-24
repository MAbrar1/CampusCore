-- CampusCore v9 tenant migration 025: admissions rules and fraud screening
-- (FAM-02, A-06, A-07, A-08, A-11).
--
-- One rules document per branch holds accepted document metadata and audited
-- OCR confirmations, the editable merit rule and published merit snapshots,
-- class seat capacities and waitlist timed offers, verified inter-school notes
-- and screening results. The row is tenant and branch scoped with RLS and an
-- optimistic version so two devices cannot silently overwrite each other.
BEGIN;

CREATE TABLE school.admission_rules_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.admission_rules_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_rules_state FORCE ROW LEVEL SECURITY;

CREATE POLICY admission_rules_state_scope ON school.admission_rules_state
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

REVOKE ALL ON school.admission_rules_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.admission_rules_state TO cc_api_runtime;

COMMIT;
