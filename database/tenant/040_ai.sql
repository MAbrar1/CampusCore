-- CampusCore v9 tenant migration 040: AI gateway safeguards
-- (FAM-17: R-01, R-02, R-03).
--
-- One branch-scoped document holds the AI governance settings (kill switch,
-- monthly and per-user budget caps, redaction rules), provider and skill
-- configuration, the human review queue of AI drafts with their sources,
-- confidence and plan, the append-only usage ledger, an audit trail and an
-- idempotent operation log. The row is tenant and branch scoped with RLS and
-- an optimistic version.
BEGIN;

CREATE TABLE school.ai_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.ai_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_state FORCE ROW LEVEL SECURITY;

CREATE POLICY ai_state_scope ON school.ai_state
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

REVOKE ALL ON school.ai_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.ai_state TO cc_api_runtime;

COMMIT;
