-- CampusCore v9 tenant migration 037: Consent registry, data-subject requests,
-- policy library and legal pack templates (FAM-14: O-05, O-06, O-04, O-08).
--
-- One branch-scoped document holds append-only consent decisions, media
-- deletion events, data-subject requests with exports and events, policy
-- versions with tamper-evident acknowledgements, legal template drafts with
-- counsel reviews, an access log for the request desk and an idempotent
-- operation log. The row is tenant and branch scoped with RLS and an
-- optimistic version.
BEGIN;

CREATE TABLE school.consent_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.consent_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.consent_state FORCE ROW LEVEL SECURITY;

CREATE POLICY consent_state_scope ON school.consent_state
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

REVOKE ALL ON school.consent_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.consent_state TO cc_api_runtime;

COMMIT;
